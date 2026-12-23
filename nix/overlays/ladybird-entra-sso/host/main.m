// Native messaging host for the Ladybird "Entra device SSO" extension.
//
// Asks the macOS SSO extension that the device is enrolled with (Microsoft
// Company Portal, Platform SSO) for the sign-in headers of a Microsoft Entra
// login URL, and hands them to the browser extension, which attaches them to
// the request. This is what Firefox does natively
// (netwerk/protocol/http/MicrosoftEntraSSOUtils.mm) and what Microsoft's
// BrowserCore does for Chrome and Edge; BrowserCore refuses any other parent
// process, hence this one.
//
// Protocol (WebExtension native messaging: 4-byte native-endian length, then
// UTF-8 JSON, on stdin/stdout):
//   {"method":"ping"}
//     -> {"ok":true,"canPerformAuthorization":<bool>}
//   {"method":"get_sso_cookies","url":"https://login.microsoftonline.com/..."}
//     -> {"ok":true,"headers":{"x-ms-RefreshTokenCredential":"...",...}}
//   anything else, or a failure
//     -> {"ok":false,"error":"..."}

#import <AppKit/AppKit.h>
#import <AuthenticationServices/AuthenticationServices.h>
#import <Foundation/Foundation.h>

// Comma-separated hosts that headers may be requested for. Set by the build.
#ifndef ENTRA_SSO_HOSTS
#define ENTRA_SSO_HOSTS "login.microsoftonline.com,login.microsoft.com,sts.windows.net"
#endif

static NSString *const kProviderURL = @"https://login.microsoftonline.com/common";
// Public constant that identifies a browser to the Microsoft broker; the same
// value Firefox sends.
static NSString *const kBrokerKey = @"kSiiehqi0sbYWxT2zOmV-rv8B3QRNsUKcU3YPc122121";
static const NSTimeInterval kRequestTimeout = 10.0;
static const uint32_t kMaxMessageLength = 1024 * 1024;

#pragma mark - Framing

static BOOL ReadFully(int fd, void *buffer, size_t length) {
  size_t done = 0;
  while (done < length) {
    ssize_t n = read(fd, (char *)buffer + done, length - done);
    if (n == 0) return NO;
    if (n < 0) {
      if (errno == EINTR) continue;
      return NO;
    }
    done += (size_t)n;
  }
  return YES;
}

static BOOL WriteFully(int fd, const void *buffer, size_t length) {
  size_t done = 0;
  while (done < length) {
    ssize_t n = write(fd, (const char *)buffer + done, length - done);
    if (n < 0) {
      if (errno == EINTR) continue;
      return NO;
    }
    done += (size_t)n;
  }
  return YES;
}

static void Reply(NSDictionary *message) {
  NSData *body = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
  if (!body) body = [@"{\"ok\":false,\"error\":\"reply is not JSON\"}" dataUsingEncoding:NSUTF8StringEncoding];
  uint32_t length = (uint32_t)body.length;
  if (!WriteFully(STDOUT_FILENO, &length, sizeof length) || !WriteFully(STDOUT_FILENO, body.bytes, body.length))
    exit(1);
}

static NSDictionary *Failure(NSString *error) {
  return @{@"ok" : @NO, @"error" : error};
}

// The SSO extension's own reason sits in the underlying error (the outer one
// is only "AuthorizationError -6000"); Microsoft's broker puts its text under
// MSALErrorDescriptionKey.
static NSString *Describe(NSError *error) {
  NSMutableArray<NSString *> *parts = [NSMutableArray array];
  NSError *current = error;
  while (current != nil && parts.count < 4) {
    id detail = current.userInfo[@"MSALErrorDescriptionKey"];
    if (![detail isKindOfClass:[NSString class]]) detail = current.localizedDescription;
    [parts addObject:[NSString stringWithFormat:@"%@ %ld: %@", current.domain, (long)current.code, detail]];
    id underlying = current.userInfo[NSUnderlyingErrorKey];
    current = [underlying isKindOfClass:[NSError class]] ? underlying : nil;
  }
  return [parts componentsJoinedByString:@" <- "];
}

#pragma mark - SSO request

static ASAuthorizationSingleSignOnProvider *Provider(void) {
  return [ASAuthorizationSingleSignOnProvider
      authorizationProviderWithIdentityProviderURL:[NSURL URLWithString:kProviderURL]];
}

static BOOL IsAllowedURL(NSString *urlString) {
  NSURLComponents *url = [NSURLComponents componentsWithString:urlString];
  if (!url || ![url.scheme.lowercaseString isEqualToString:@"https"] || url.host.length == 0) return NO;
  NSArray<NSString *> *hosts = [@ENTRA_SSO_HOSTS componentsSeparatedByString:@","];
  return [hosts containsObject:url.host.lowercaseString];
}

@interface SSORequest : NSObject <ASAuthorizationControllerDelegate>
@property(nonatomic, copy) void (^completion)(NSDictionary *reply);
@property(nonatomic, strong) ASAuthorizationController *controller;
@end

@implementation SSORequest

// Answers once: with the result, the error, or the timeout, whichever is first.
- (void)finish:(NSDictionary *)reply {
  void (^completion)(NSDictionary *) = self.completion;
  if (!completion) return;
  self.completion = nil;
  self.controller = nil;
  completion(reply);
}

- (void)startForURL:(NSString *)urlString {
  ASAuthorizationSingleSignOnProvider *provider = Provider();
  if (!provider || !provider.canPerformAuthorization) {
    [self finish:Failure(@"no SSO extension handles login.microsoftonline.com on this device")];
    return;
  }

  ASAuthorizationSingleSignOnRequest *request = [provider createRequest];
  request.requestedOperation = @"get_sso_cookies";
  request.userInterfaceEnabled = NO;
  request.authorizationOptions = @[
    [NSURLQueryItem queryItemWithName:@"sso_url" value:urlString],
    [NSURLQueryItem queryItemWithName:@"types_of_header" value:@"0"],
    [NSURLQueryItem queryItemWithName:@"broker_key" value:kBrokerKey],
    [NSURLQueryItem queryItemWithName:@"msg_protocol_ver" value:@"4"],
  ];

  self.controller = [[ASAuthorizationController alloc] initWithAuthorizationRequests:@[ request ]];
  self.controller.delegate = self;
  [self.controller performRequests];

  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRequestTimeout * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
                   [self finish:Failure(@"the SSO extension did not answer in time")];
                 });
}

- (void)authorizationController:(ASAuthorizationController *)controller
    didCompleteWithAuthorization:(ASAuthorization *)authorization {
  id credential = authorization.credential;
  if (![credential isKindOfClass:[ASAuthorizationSingleSignOnCredential class]]) {
    [self finish:Failure(@"the SSO extension answered with an unexpected credential")];
    return;
  }

  // sso_cookies: {"device_headers":[{"header":{"x-ms-DeviceCredential":"…"},"tenant_id":"…"}],
  //               "prt_headers":[{"header":{"x-ms-RefreshTokenCredential":"…"},"home_account_id":"…"}]}
  NSHTTPURLResponse *response = ((ASAuthorizationSingleSignOnCredential *)credential).authenticatedResponse;
  id cookies = response.allHeaderFields[@"sso_cookies"];
  if (![cookies isKindOfClass:[NSString class]]) {
    [self finish:Failure(@"the SSO extension answered without sso_cookies")];
    return;
  }
  id parsed = [NSJSONSerialization JSONObjectWithData:[(NSString *)cookies dataUsingEncoding:NSUTF8StringEncoding]
                                              options:0
                                                error:nil];
  if (![parsed isKindOfClass:[NSDictionary class]]) {
    [self finish:Failure(@"sso_cookies is not a JSON object")];
    return;
  }

  NSMutableDictionary<NSString *, NSString *> *headers = [NSMutableDictionary dictionary];
  for (NSString *group in @[ @"device_headers", @"prt_headers" ]) {
    id entries = ((NSDictionary *)parsed)[group];
    if (![entries isKindOfClass:[NSArray class]]) continue;
    for (id entry in (NSArray *)entries) {
      if (![entry isKindOfClass:[NSDictionary class]]) continue;
      id header = ((NSDictionary *)entry)[@"header"];
      if (![header isKindOfClass:[NSDictionary class]]) continue;
      for (id name in (NSDictionary *)header) {
        id value = ((NSDictionary *)header)[name];
        if ([name isKindOfClass:[NSString class]] && [value isKindOfClass:[NSString class]]) headers[name] = value;
      }
    }
  }

  if (headers.count == 0) {
    [self finish:Failure(@"the SSO extension answered with no sign-in headers")];
    return;
  }
  [self finish:@{@"ok" : @YES, @"headers" : headers}];
}

- (void)authorizationController:(ASAuthorizationController *)controller didCompleteWithError:(NSError *)error {
  [self finish:Failure(Describe(error))];
}

@end

#pragma mark - Dispatch

// Runs on the main queue; calls back there, exactly once.
static void HandleMessage(id message, void (^completion)(NSDictionary *reply)) {
  if (![message isKindOfClass:[NSDictionary class]]) {
    completion(Failure(@"the message is not a JSON object"));
    return;
  }
  id method = ((NSDictionary *)message)[@"method"];

  if ([method isEqual:@"ping"]) {
    ASAuthorizationSingleSignOnProvider *provider = Provider();
    BOOL canPerform = provider != nil && provider.canPerformAuthorization;
    completion(@{@"ok" : @YES, @"canPerformAuthorization" : canPerform ? @YES : @NO});
    return;
  }

  if ([method isEqual:@"get_sso_cookies"]) {
    id url = ((NSDictionary *)message)[@"url"];
    if (![url isKindOfClass:[NSString class]] || !IsAllowedURL(url)) {
      completion(Failure(@"the url is not an https URL of an allowed sign-in host"));
      return;
    }
    SSORequest *request = [[SSORequest alloc] init];
    // The block keeps the request alive until it has answered.
    request.completion = ^(NSDictionary *reply) {
      completion(reply);
    };
    [request startForURL:url];
    return;
  }

  completion(Failure(@"unknown method"));
}

int main(void) {
  @autoreleasepool {
    // ASAuthorizationController wants an application and a main run loop;
    // nothing of this process is ever shown.
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];

    // One message at a time: read, answer, read the next. The browser closes
    // stdin when it is done.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      for (;;) {
        uint32_t length = 0;
        if (!ReadFully(STDIN_FILENO, &length, sizeof length)) exit(0);
        if (length == 0 || length > kMaxMessageLength) exit(1);
        NSMutableData *body = [NSMutableData dataWithLength:length];
        if (!ReadFully(STDIN_FILENO, body.mutableBytes, length)) exit(1);

        id message = [NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
        dispatch_semaphore_t answered = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_main_queue(), ^{
          HandleMessage(message, ^(NSDictionary *reply) {
            Reply(reply);
            dispatch_semaphore_signal(answered);
          });
        });
        dispatch_semaphore_wait(answered, DISPATCH_TIME_FOREVER);
      }
    });

    [[NSRunLoop mainRunLoop] run];
  }
  return 0;
}
