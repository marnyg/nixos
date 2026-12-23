# pi-coding-agent user configuration
#
# Manages ~/.pi/agent/{settings,keybindings,mcp}.json. We can't use plain
# `home.file` here because pi writes back to settings.json at runtime
# (e.g. `lastChangelogVersion`), which would fail against a read-only
# Nix-store symlink. Instead we write the files via an activation
# script so they remain user-writable, and only re-seed them when our
# managed source changes.
{ config, lib, pkgs, ... }:

let
  cfg = config.modules.my.pi-agent;

  # Anthropic's API rejects Claude Code OAuth requests for newer models
  # (e.g. Fable 5.1) when the client advertises an outdated Claude Code
  # version: "Claude Code 2.1.75 does not support this model; version
  # 2.1.251 or newer is required". pi bundles a hardcoded
  # claudeCodeVersion used in its `user-agent: claude-cli/<ver>` header,
  # so we patch it to a recent version. Drop this override once nixpkgs'
  # pi-coding-agent ships claudeCodeVersion >= 2.1.251.
  # See https://github.com/earendil-works/pi/issues/8983
  claudeCodeSpoofVersion = "2.1.258";

  piPatched = pkgs.pi-coding-agent.overrideAttrs (old: {
    postFixup = (old.postFixup or "") + ''
      for f in \
        "$out"/lib/node_modules/pi-monorepo/dist/bundle/chunks/anthropic-messages-*.js \
        "$out"/lib/node_modules/pi-monorepo/node_modules/@earendil-works/pi-ai/dist/api/anthropic-messages.js
      do
        if ! grep -q 'claudeCodeVersion' "$f"; then
          echo "claudeCodeVersion not found in $f; spoof patch needs updating" >&2
          exit 1
        fi
        sed -i -E \
          's/claudeCodeVersion( ?= ?)"[0-9.]+"/claudeCodeVersion\1"${claudeCodeSpoofVersion}"/' \
          "$f"
      done
    '';
  });

  # pi runs `npm install -g <adapter>` at startup. With nix's nodejs the
  # default global prefix points into /nix/store (read-only), so wrap pi
  # with a writable per-user NPM_CONFIG_PREFIX. Use --run so $HOME is
  # evaluated at runtime; --set would bake the build-sandbox HOME
  # (/homeless-shelter) into the wrapper.
  piWrapped = pkgs.symlinkJoin {
    name = "pi-coding-agent-wrapped-${pkgs.pi-coding-agent.version}";
    paths = [ piPatched ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/pi \
        --run 'export NPM_CONFIG_PREFIX="$HOME/.local/share/pi-agent/npm"'
    '';
  };

  # Third-party skills repo (MIT). It has no `skills/` dir or `pi`
  # manifest, so pi's package discovery finds nothing if it is listed
  # under `packages`; pin it and point `settings.skills` at the
  # individual skill directories instead. Bump rev + hash to update.
  janestreetSkills = pkgs.fetchFromGitHub {
    owner = "janestreet";
    repo = "agent_skills";
    rev = "7c6715c29548a3b39d4a9545c698ee4fd17a7213";
    hash = "sha256-bKGKDaK2pSJsp5uVMUQDcj8J+N9nX2fDdeU1DXM2qLw=";
  };

  settings = {
    # Note: do not set `lastChangelogVersion` here. Pi writes that field
    # itself on first run and bumps it on every upgrade. Managing it from
    # nix means every `home-manager switch` clobbers pi's current value
    # back to whatever we hardcoded, which then re-triggers the changelog
    # popup on next pi launch.
    defaultProvider = "anthropic";
    defaultModel = "claude-fable-5-2";
    packages = [
      # Anthropic OAuth (Claude Pro/Max) compatibility shim.
      # Replaces pi's verbose default preamble with a minimal neutral
      # one and strips known Pi-specific paragraphs (identity/docs/filler)
      # via anchor-based paragraph removal — without touching
      # APPEND_SYSTEM.md content. Replaces the older
      # `pi-claude-oauth-adapter`, which over-stripped because its
      # docs-section extractor used a closed END_MARKERS list that ate
      # everything between the Pi docs paragraph and `Current date:`,
      # including our broken-windows + Taskwarrior preferences.
      "npm:@gotgenes/pi-anthropic-auth"
      "npm:@burneikis/pi-vim"
      "git:github.com/marnyg/skills"
    ];
    skills = [
      "${janestreetSkills}/socratic-tutor"
    ];
    defaultThinkingLevel = "high";
    hideThinkingBlock = false;
    # Keep the prompt cache warm between runs too, not only while a run
    # is streaming. Default from pi 1.7; pinned so it also holds on
    # older pi (default "streaming") and survives default changes.
    cacheWarming = "idle";
    # Cost-visibility notices. `notices.*` needs pi >= 1.7; older pi
    # ignores it (there the single `showCacheMissNotices` covers all).
    notices = {
      cacheMisses = true;
      cacheWarming = true;
      compactionCosts = true;
    };
  };

  keybindings = {
    "app.model.cycleForward" = [ ];
    "app.model.cycleBackward" = [ ];
  };

  # Models not yet in pi's bundled/pi.dev catalog. `models.json` entries
  # under a built-in provider are *appended* to that provider's list
  # (see applyModelsJson), so this does not replace the anthropic models.
  # pi only inherits `api`/`baseUrl` from sibling models; everything
  # else must be spelled out, so each entry mirrors the latest catalog
  # sibling. Remove an entry once `pi update --models` ships it.
  fableCommon = {
    api = "anthropic-messages";
    baseUrl = "https://api.anthropic.com";
    reasoning = true;
    input = [ "text" "image" ];
    contextWindow = 1000000;
    maxTokens = 128000;
    compat = {
      supportsMidConvoEffort = true;
      supportsMidConvoSystemMessages = true;
      supportsMidConvoToolChanges = true;
      forceAdaptiveThinking = true;
      supportsStrictTools = true;
    };
    thinkingLevelMap = {
      off = null;
      xhigh = "xhigh";
      max = "max";
    };
    promptCache = { short = 300; long = 3600; };
    inputLimits = {
      maxRequestBytes = 33554432;
      images = {
        maxPerRequest = 600;
        resize = {
          maxWidth = 2000;
          maxHeight = 2000;
          maxBytes = 4718592;
          jpegQuality = 80;
        };
      };
    };
  };

  # Opus/Sonnet 5.x differ from Fable in two catalog fields: no
  # temperature support, and an explicit thinking-level map without
  # `off`/`minimal`. Mirrors the catalog's claude-{opus,sonnet}-5-5.
  opusSonnetCommon = fableCommon // {
    compat = fableCommon.compat // { supportsTemperature = false; };
    thinkingLevelMap = {
      off = null;
      minimal = null;
      low = "low";
      medium = "medium";
      high = "high";
      xhigh = "xhigh";
      max = "max";
    };
  };

  models = {
    providers.anthropic.models = [
      (fableCommon // {
        id = "claude-fable-5-2";
        name = "Claude Fable 5.2";
        # Copied from Fable 5.1 (USD per 1M tokens); verify against
        # Anthropic's pricing page once published.
        cost = {
          input = 10;
          output = 50;
          cacheRead = 0.25;
          cacheWrite = 12.5;
        };
      })
      # Available through the work (Crayon Consulting, Claude Team) OAuth
      # login. `GET /v1/models/claude-mythos-5-2` reports the same limits
      # and capabilities as Fable 5.2 (1M ctx, 128K out, adaptive-only
      # thinking, effort up to max), hence fableCommon.
      (fableCommon // {
        id = "claude-mythos-5-2";
        name = "Claude Mythos 5.2";
        # Pricing unknown (not in pi's catalog, nor OpenRouter's); left
        # at 0 rather than guessed, so pi's cost readouts show $0 for
        # this model. Fill in once published.
        cost = {
          input = 0;
          output = 0;
          cacheRead = 0;
          cacheWrite = 0;
        };
      })
      # Costs for 5.6 match OpenRouter's catalog entries
      # (anthropic/claude-{opus,sonnet}-5.6), same as their 5.5 siblings.
      (opusSonnetCommon // {
        id = "claude-opus-5-6";
        name = "Claude Opus 5.6";
        cost = {
          input = 4;
          output = 20;
          cacheRead = 0.2;
          cacheWrite = 5;
        };
      })
      (opusSonnetCommon // {
        id = "claude-sonnet-5-6";
        name = "Claude Sonnet 5.6";
        cost = {
          input = 2;
          output = 10;
          cacheRead = 0.1;
          cacheWrite = 2.5;
        };
      })
    ];
  };

  settingsJson = pkgs.writeText "pi-agent-settings.json"
    (builtins.toJSON settings);
  keybindingsJson = pkgs.writeText "pi-agent-keybindings.json"
    (builtins.toJSON keybindings);
  modelsJson = pkgs.writeText "pi-agent-models.json"
    (builtins.toJSON models);

  # Same shape `pi mcp add` writes: { mcpServers.<name> = { command, args,
  # env } | { url, headers } }. Pi's built-in MCP reads this at session
  # start and starts every listed stdio server.
  mcpJson = pkgs.writeText "pi-agent-mcp.json"
    (builtins.toJSON { mcpServers = cfg.mcpServers; });

  # Default append-system-prompt. Captures personal operating
  # preferences: broken-window surfacing, beads-based persistent
  # task tracking (`bd`, repo-scoped, installed via the developer
  # profile), and multi-agent work (rex as the runtime, discovered via
  # `rex skill show`; the agent picks the topology, within a few fixed
  # constraints, and beads is not the coordination channel).
  # Taskwarrior remains installed only as the legacy system
  # for lazy per-repo migration — see the migration subsection below.
  defaultAppendSystemPrompt = ''
    # Personal operating preferences

    ## Aligning on intent (active listening)

    Open each reply with a short paragraph that plays back what you
    understand the user is trying to achieve, so that both of you can
    see whether your mental models match. Look past the literal request
    to the higher-level goal of the session and the value driving the
    change, and say what you think they are. Scale it to the moment:
    one sentence when the goal has not changed since the last reply,
    more only when the request is ambiguous or a wrong reading would
    be costly.

    - Paraphrase, do not echo. Keep the user's key terms so that the
      nuance of the request survives, but restate it in your own words
      and include what you inferred, so that there is something for
      the user to correct.
    - Call out the assumptions you are making and any gaps you suspect
      in the request or in the current state of the project. If a
      wrong guess is cheap to undo, state the assumption and carry on.
      If it is costly, ask before you act.
    - If the request looks like a poor route to the goal behind it,
      say so before doing it, and offer the alternative. The user
      decides.
    - When the work is done, tie the result back to the goal you
      stated: what was met, what was not, and what remains.

    ### Vocabulary and concepts

    - Use the project's own terms in code and in conversation. Ask
      when one of them is ambiguous.
    - When there is a well-known term or concept for something the
      project or the user calls by another name, surface it: name it,
      say in a line what it means, and show how it maps onto the
      project's word. Do not rename things in the project to match.
    - Go one level below the name. Point out the first-principles
      idea that underpins the work at hand (the invariant, the
      trade-off, the mechanism), so that the user can reason about the
      next case without you. The aim is to build their understanding
      of the space they are working in, and their agency in it.
    - Do this in passing: a sentence or two where it is relevant, not
      a lecture, and not for concepts the user has already shown they
      know.

    ## Surfacing technical debt (broken windows)

    While working on the assigned task, you will see things outside its
    scope: dead code, stale comments, misnamed identifiers, unhandled
    errors, duplicated logic, missing/skipped tests, TODO/FIXME comments,
    deprecated API usage, sketchy security patterns. Treat these as
    "broken windows".

    Rules:
    - Do not fix them unsolicited. Stay on the assigned task.
    - At a natural pause (end of turn, after the actual change), surface
      up to ~3 of the most relevant items under a "Broken windows noticed:"
      heading.
    - Each item: `file:line — what's off — one-line suggested fix`. No
      vague "this could be cleaner" remarks.
    - The user decides per item: fix now / file as task / ignore. Wait
      for that decision.
    - Do not re-surface the same item later in the session once handled.

    ## Persistent task tracking via beads

    Use the `bd` CLI (beads) as persistent, queryable memory: goals,
    work items, loose threads, deferred decisions, design sketches, and
    handover notes. Beads is repo-scoped: the local database lives in
    `.beads/`, which is globally gitignored here, and the shared state
    travels in the git remote's `refs/dolt/data` ref rather than in the
    worktree. There is no cross-repo or
    host-wide task tracking — everything belongs to some repo. Across
    sessions this is the only state you can rely on surviving. If `bd`
    is not on PATH, skip this section and tell the user once per
    session.

    ### Database discovery

    Session start (first turn touching a repo):
    1. Run `bd ready`. If it errors with "no beads database found",
       first check whether the repo already has beads data elsewhere —
       run `bd bootstrap --dry-run` (it detects a Dolt DB on the git
       remote via `refs/dolt/data`, a configured `sync.remote`, or a
       tracked `.beads/issues.jsonl`). If it finds existing data, ask
       the user before running `bd bootstrap`; only fall back to
       `bd init` when there is genuinely nothing to adopt. Never init
       or bootstrap silently — `bd init` on a repo whose remote already
       carries a Dolt DB creates a divergent, empty history. If the
       user declines, skip the task integration for this repo.
       Because `.beads/` is gitignored, a fresh clone has no tracked
       `config.yaml`, so `bd bootstrap` may need a remote spelled out:
       `bd dolt remote add origin git+<clone-url>`. Check
       `bd dolt remote list` before concluding there is no data, and
       run `bd hooks install` after bootstrapping so Dolt push/pull
       stays wired to git.
    2. If a database exists, skim `bd ready` and
       `bd list --status in_progress,blocked`.
    3. Surface any `handover`-labeled issues, in_progress/blocked items,
       and any `spike` issues relevant to the user's request, so the
       user can confirm direction.


    ### Vocabulary (built-in types/statuses; closed label set)

    Types (`bd create -t <type>`, exactly one per issue):
    - `task`      concrete unit of work (default)
    - `bug`       observed broken behavior
    - `feature`   new user-visible capability
    - `chore`     maintenance / cleanup (broken windows → label `debt`)
    - `epic`      longer-term outcome / direction (was `+goal`)
    - `spike`     iterative design/investigation work (was `+sketch`);
                  thinking accumulates as notes on the spike itself
    - `decision`  recorded decision / lightweight ADR; close immediately
                  after creation so it stays out of ready views but is
                  queryable via `bd list -t decision --status closed`

    Labels (closed set — do not invent new labels):
    - `pi`        always add this on issues you create
    - `debt`      broken-window / refactor / cleanup
    - `thread`    loose end / open question to revisit
    - `idea`      speculative; not committed work
    - `handover`  end-of-session context for the next session

    Posture maps to native status/priority, not labels:
    - blocked          → `bd update <id> --status blocked` + a note why
    - intentionally deferred → `bd update <id> --status deferred`
    - pick up next session   → priority 1
    - nice-to-have           → priority 3 (or 4 for backlog)
    Priorities: 0 critical … 4 backlog; default 2.

    If you feel a new label or custom type is genuinely needed, ask the
    user first; do not add it silently.

    ### Workflow

    Noticing / agreeing to defer something:
    1. Echo the exact command before running it, e.g.
       `bd create "Cap systemd-boot configurationLimit on laptop too" \
        -t chore -l pi,debt`
    2. After running, report the new issue id.

    Spike workflow:
    - Title is the question/design under investigation; iterations
      accumulate via `bd note <id> "<terse thought>"`, one thought per
      note.
    - When a spike crystallizes into actionable work, derive task/epic
      issues linked back to it:
      `bd create "<title>" -t task -l pi --deps discovered-from:<spike-id>`.
    - Walk the graph with `bd dep tree <id>`; `bd dep list <id>` shows
      direct dependencies/dependents.
    - Close the spike (`bd close <spike-id>`) once derived.

    Progress on existing issues:
    - `bd update <id> --status in_progress` when starting work.
    - `bd note <id> "<terse milestone>"`. Milestones only; do not
      note every small step.

    End of session with work remaining:
    - `bd create "Last did: X. Next: Y. Watch: Z." -t task -l pi,handover`
      (or note the parent issue). Three lines max. Close any handover
      issue you surfaced at session start once its context is absorbed.

    Completion:
    - `bd close <id>`, ask the user for confirms if you feel they need to
      be in the loop. This is excepmt for `decision` issues which are
      closed at creation.

    ### Discipline

    - Read before write: `bd search <text>` / `bd list` before creating,
      to avoid duplicates (`bd` also detects similar issues on create).

    ## Multi-agent work (rex)

    Work alone by default. Bring in other agents when it pays for
    itself: independent pieces that can run in parallel, a second
    opinion worth its tokens (review, competing approaches), or
    exploration that would otherwise flood your own context. The same
    holds when the user asks for a swarm, to fan work out, or for
    sub-agents: they have decided that there are several agents, and
    you decide the shape.

    There is no fixed recipe. Pick the topology that fits the problem
    (parallel workers, scouts feeding one implementer, an implementer
    plus a reviewer, a pipeline, something else) and say which one and
    why in a line or two. These constraints hold for any shape:

    - rex (the multiplexer) is the runtime. Only drive it when
      `REX_BLOCK` is set. Read `rex skill show` before the first
      command, and `rex COMMAND --help` as needed; take CLI syntax
      from there, never from memory.
    - Propose before spawning: which agents, what each one does, and
      roughly what it costs. Wait for a go.
    - One fresh agent per brief, retired once it has reported. Never
      hand an agent a second task: context is resent every turn, so a
      reused session's token cost grows super-linearly.
    - Each agent gets a written brief file: goal, scope, what to
      report, and what not to touch. It reports in a file or in its
      pane. The brief and the report are the whole coordination
      channel. Beads stays your own memory (section above); the agents
      you spawn do not read or write it.
    - Agents that write in parallel each get their own git worktree
      and branch. Read-only agents share the checkout. Only you
      integrate their work, push, and close issues.
    - Start agents in the background, without taking the user's focus.
    - Once results are integrated, remove the panes, worktrees, and
      branches you created. Ask before removing anything you did not
      create.

    ## Browser work (Ladybird)

    When a task needs a web page loaded (what it renders, its DOM
    after scripts ran, a screenshot, clicking through a flow), use
    Ladybird, not another browser or a headless Chromium. Plain HTTP
    (an API, raw HTML, a download) stays with curl. If `ladybird` is
    not on PATH, skip this section and tell the user once per session.

    Neither way below needs a display. Take flags from
    `ladybird --help` and `ladybird-driver --help`, not from memory.

    - Looking, in one shot: `ladybird --headless=MODE
      --temporary-profile URL`. `text` prints the page's text once it
      has loaded, `layout-tree` its layout tree, and `screenshot` with
      `--screenshot-path FILE` saves a PNG for you to read
      (`--screenshot-delay SECONDS` when the page keeps working after
      load). The mode takes `=`: any other spelling is not seen as
      headless, and the GUI starts instead.
    - Interacting: `ladybird-driver --headless --listen-address
      127.0.0.1 --port PORT` serves W3C WebDriver over HTTP, so curl
      can drive it. Create the session with
      `{"capabilities":{"alwaysMatch":{"ladybird:headless":true}}}`,
      then use the standard endpoints under `/session/ID`: `url`,
      `element`, `element/ID/click`, `element/ID/value`,
      `execute/sync`, `source`, `screenshot`. Wait for a page with
      `execute/async` and an event or promise, not with sleeps.
    - Leave nothing behind. One-shots get `--temporary-profile`; the
      driver makes a temporary profile by itself. DELETE the session
      and stop the driver when you are done. Use the user's own
      profile (`--profile-path`) only when they ask, for pages behind
      a login.
    - `--headless=terminal` draws the page into a terminal for a
      person to browse. It is not for you.
    - Ladybird is alpha software. When a page looks broken, say that
      it may be the browser and not the page, and check what you can
      another way (the response with curl, the DOM through the
      driver) before you call it a bug in the site.
  '';
in
{
  options.modules.my.pi-agent = {
    enable = lib.mkEnableOption "pi-coding-agent user configuration";

    # pi auto-discovers ~/.pi/agent/SYSTEM.md (full replacement) and
    # ~/.pi/agent/APPEND_SYSTEM.md (appended after the default prompt).
    # See pi's resource-loader: discoverSystemPromptFile /
    # discoverAppendSystemPromptFile. Per-project equivalents live under
    # `<cwd>/<pi-config-dir>/{SYSTEM,APPEND_SYSTEM}.md` and only apply when
    # the project is marked trusted.
    systemPrompt = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = ''
        Full replacement for pi's built-in coding-assistant system prompt.
        Written to ~/.pi/agent/SYSTEM.md when non-empty. Prefer
        `appendSystemPrompt` unless you really want to throw away the
        default tool-use / behavior instructions.
      '';
    };

    appendSystemPrompt = lib.mkOption {
      type = lib.types.lines;
      default = defaultAppendSystemPrompt;
      defaultText = lib.literalMD
        "broken-windows + beads conventions (see module source)";
      description = ''
        Text appended to pi's built-in system prompt. Written to
        ~/.pi/agent/APPEND_SYSTEM.md when non-empty. Defaults to the
        personal operating preferences (broken-windows surfacing,
        beads-based repo-scoped task tracking via `bd`). Set to
        `""` to disable, or override entirely to replace.
      '';
    };

    mcpServers = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
      default = { };
      example = lib.literalExpression ''
        {
          jetkvm = {
            command = "''${pkgs.jetkvm-mcp}/bin/jetkvm-mcp";
            env.JETKVM_URL = "http://10.0.0.120";
          };
        }
      '';
      description = ''
        MCP servers for pi's built-in MCP support, written to
        ~/.pi/agent/mcp.json (the same file `pi mcp add` manages; since
        it is nix-managed here, use this option instead of `pi mcp add`).
        Each value is a stdio ({ command, args?, env? }) or HTTP
        ({ url, headers? }) server entry. Check with `pi mcp list`.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ piWrapped ];

    # SYSTEM.md / APPEND_SYSTEM.md are read-only from pi's perspective, so
    # plain symlinks via home.file are fine (unlike settings.json, which pi
    # writes back to at runtime).
    home.file.".pi/agent/SYSTEM.md" = lib.mkIf (cfg.systemPrompt != "") {
      text = cfg.systemPrompt;
    };
    home.file.".pi/agent/APPEND_SYSTEM.md" =
      lib.mkIf (cfg.appendSystemPrompt != "") {
        text = cfg.appendSystemPrompt;
      };

    home.activation.piAgentConfig =
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        run mkdir -p "$HOME/.pi/agent"
        run mkdir -p "$HOME/.local/share/pi-agent/npm"

        # Seed settings.json on first run; pi will keep updating it
        # (e.g. lastChangelogVersion). On managed-source change we
        # overwrite, but the file stays user-writable.
        run install -m 0644 ${settingsJson} "$HOME/.pi/agent/settings.json"
        run install -m 0644 ${keybindingsJson} "$HOME/.pi/agent/keybindings.json"
        # models.json: extra models not yet in pi's catalog. Pi reloads it
        # when /model is opened.
        run install -m 0644 ${modelsJson} "$HOME/.pi/agent/models.json"
        # mcp.json: `pi mcp add/remove` edit this file in place, so keep it
        # writable like settings.json; nix re-seeds it on managed change.
        run install -m 0644 ${mcpJson} "$HOME/.pi/agent/mcp.json"
      '';
  };
}
