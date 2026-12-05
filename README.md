# **ocd** — Isolated Docker Sandbox for AI Coding Agents

> [!NOTE]
> I am paranoid enough about letting AI agents run freely on my system, but I couldn't afford to buy a mac mini or separate PC just for running coding agents. Nor I wanted to dual boot or use VMs etc. So I created this project initially for running just opencode in container using a shell alias OCD. Soon this evolved to run: ClaudeCode, OMP, Codex etc. I liked the acronym enough that both the CLI and repo now carry the name `ocd`. I now know that my system is as safe as the docker system and that's good enough for now.

Run AI coding agents securely without exposing your entire filesystem and secrets to the agent:
1. `ocd` uses a non-root Docker container with short-lived, host-minted GitHub App authentication tokens.
1. Use built-in Bifrost LLM/MCP proxy support and avoid giving secrets directly to agents.
1. Back up and migrate to different device by copying `data/` folder.

**Available CLI Agents:**

| Agent | Status | How to Run |
| :--- | :--- | :--- |
| **OpenCode (`opencode`)** | Default | `ocd` |
| **Claude Code (`claude`)** | Supported | `ocd -a claude` *(or set up `ccd` symlink)* |
| **Oh My Pi (`omp`)** | Supported | `ocd -a omp` *(or set up `ompd` symlink)* |

*(Set `DEFAULT_AGENT="claude"` or `DEFAULT_AGENT="omp"` in `data/secrets/host.env`—or export `DEFAULT_AGENT` in your shell—to change what `ocd` launches by default.)*

Works on **macOS** and **Linux**.

---

## Security & Isolation Architecture

Running an autonomous coding agent directly on your host exposes `~/.ssh`, cloud tokens (`~/.aws`, `~/.kube`), and your entire home directory. `ocd` isolates each session with layered boundaries:

| Security Layer | Implementation | What It Prevents |
| :--- | :--- | :--- |
| **Filesystem Isolation** | Mounts only your target workspace directory rather than `~`. | Blocks the agent from reading sibling repos, host dotfiles, or system credentials. |
| **GitHub App Identity** | Authenticates `git` and `gh` as a scoped GitHub App bot (`your-app[bot]`) instead of `~/.ssh` or PATs. | Prevents "Shadow AI" commits and limits repo access strictly to selected repositories. |
| **Zero Private Key Exposure** | Keeps `github-app.pem` strictly on the host (`data/secrets/`). Mounts only a 1-hour installation token at `/run/secrets/github_token:ro` (auto-refreshed every 40 min). | Prevents the master GitHub App private key from being exfiltrated via prompt injection or dependencies. |
| **Self-Repo Execution Guard** | Blocks `ocd` from running inside or overlapping the `ocd` runner repo unless `--allow-self` is passed. | Prevents accidental mounting of `data/secrets/` and host runner state into the agent container. |
| **Zero-Secret LLM & MCP Mode** | Optional host-side **[Bifrost Gateway](#bifrost-zero-secret-gateway-llms--mcps)** holds master LLM/MCP keys outside Docker; the container only receives a virtual key. | Keeps real `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, and tool secrets out of container memory and `printenv`. |
| **Native Non-Root Execution** | Container runs natively as non-root `agent` matching your host UID/GID at build time. | Reduces breakout blast radius and keeps host file ownership clean without slow `chown -R` crawls. |
| **Ephemeral Containers (`--rm`)** | Every invocation launches a fresh container (`docker run --rm`) that auto-deletes on exit, while keeping the built Docker image cached (~0.4s startup). | Eliminates leftover container state between runs; use `--sandbox` to also disable persistent `data/` mounts. |
| **Runtime Hardening** | `--security-opt=no-new-privileges:true`, `--pids-limit 1024`, and `--init` (`tini`). | Blocks SUID escalation, fork-bombs, and zombie compiler/test processes. |

---

## Quickstart
Follow these steps in order:

### 1. Clone the Repository
Clone into your home directory (recommended). If cloning elsewhere, replace `~/ocd` (and `$HOME/ocd` in the steps below) with your chosen directory:

```bash
git clone https://github.com/EngCamp/ocd.git ~/ocd
cd ~/ocd
```

### 2. Add the `ocd` Alias to Your Shell
Make `ocd` executable and add the alias now so `ocd` commands in the next steps work anywhere *(if you cloned outside `~/ocd`, replace `$HOME/ocd` with your actual directory path)*:

```bash
chmod +x ~/ocd/ocd

# macOS (zsh):
echo 'alias ocd="$HOME/ocd/ocd"' >> ~/.zshrc && source ~/.zshrc
# Optional shortcuts for Claude Code and OMP:
# echo 'alias ccd="$HOME/ocd/ocd -a claude"' >> ~/.zshrc && source ~/.zshrc
# echo 'alias ompd="$HOME/ocd/ocd -a omp"' >> ~/.zshrc && source ~/.zshrc

# Linux (bash):
echo 'alias ocd="$HOME/ocd/ocd"' >> ~/.bashrc && source ~/.bashrc
# Optional shortcuts for Claude Code and OMP:
# echo 'alias ccd="$HOME/ocd/ocd -a claude"' >> ~/.bashrc && source ~/.bashrc
# echo 'alias ompd="$HOME/ocd/ocd -a omp"' >> ~/.bashrc && source ~/.bashrc
```
*(Alternatively, symlink `ocd` into `~/.local/bin` or `/usr/local/bin`)*

### 3. Configure Secrets (`data/secrets/`)

All secrets are kept under `data/secrets/` on the host and are never mounted into the container.

1. **Create a GitHub App & Save the Private Key (`data/secrets/github-app.pem`):**
   * Open [New GitHub App](https://github.com/settings/apps/new) (or in your Org: **Settings &rarr; Developer settings &rarr; GitHub Apps &rarr; New GitHub App**).
   * Enter a **GitHub App name** (e.g., `my-ocd-bot`) and any **Homepage URL** (e.g., `https://github.com/EngCamp/ocd`).
   * **Uncheck** **Webhook &rarr; Active** *(required, otherwise GitHub asks for a webhook URL)*.
   * Under **Repository permissions**, grant:
     * **Contents:** `Read and write` *(push branches/commits)*
     * **Pull requests:** `Read and write` *(open/comment on PRs)*
     * *(Optional)* Add any other scopes/permissions you need (e.g., **Issues**, **Actions: Read-only**), avoiding **Administration**.
   * Click **Create GitHub App**. On the App's **General** page:
     * Copy your **App ID** and **App Slug** *(the URL name after `github.com/apps/`)*.
     * Scroll down and click **Generate a private key** to download the `.pem` file, then move and lock it:
       ```bash
       mv ~/Downloads/your-app.private-key.pem ~/ocd/data/secrets/github-app.pem
       chmod 600 ~/ocd/data/secrets/github-app.pem
       ```
   * Click **Install App** in the left sidebar, choose your target account/org, pick **Only select repositories** *(recommended to limit access to specific repos)* or **All repositories** *(access to all current & future repos in that org/account)*, and copy the **Installation ID** from the browser URL (`.../installations/<id>`).
   *(See [GitHub App Setup & Multi-Org Behavior](#github-app-setup--multi-org-behavior) for using one App across multiple organizations.)*

2. **Configure Host Runner (`data/secrets/host.env`):**
   [Mandatory] Copy `host.env` and paste the **App ID**, **Installation ID**, and **App Slug** you just copied:
   ```bash
   cp data/secrets/host.env.example data/secrets/host.env
   ```
   *(These secrets are used strictly by the host `ocd` runner to mint short-lived tokens and are **never** mounted or exposed to the Agent Docker container. Note: `GH_INSTALLATION_ID` is unique per GitHub Org and acts as your default fallback—when running inside any GitHub repository, `ocd` automatically detects the installation ID for that organization).*
   ```dotenv
   GH_APP_ID="123456"
   GH_INSTALLATION_ID="87654321"
   GH_APP_SLUG="your-org-ocd-bot"
   GH_APP_KEY_PATH="./data/secrets/github-app.pem"
   DEFAULT_AGENT="opencode"   # Optional: opencode (default), claude, or omp
   OCD_IMAGE="ocd:latest"
   BIFROST_PORT="8321"
   ```

3. **Configure Container Agent (`data/secrets/container.env`):**
   Copy the template (`cp data/secrets/container.env.example data/secrets/container.env`) and choose **Option A** or **Option B** in [container.env.example](data/secrets/container.env.example):

   * **Option A — Hardened Bifrost Gateway Mode (Most Secure, Zero-Secret Sandbox, Recommended):**
     1. Generate a one-time Bifrost setup token and save it in `data/secrets/bifrost.env` *(required on first launch to create your Bifrost admin login; optionally add master LLM/MCP keys here or configure them in the UI)*:
        ```bash
        cp data/secrets/bifrost.env.example data/secrets/bifrost.env
        openssl rand -hex 24   # Paste into BIFROST_SETUP_TOKEN in data/secrets/bifrost.env
        ```
     2. Start the gateway sidecar and open its UI, paste your `BIFROST_SETUP_TOKEN` to create your admin account, then add upstream LLM providers, MCP servers, budgets, and generate a **Virtual Key** (`sk-bf-...`):
        ```bash
        ocd gateway start
        ocd gateway ui
        ```
     3. Paste that Virtual Key into `data/secrets/container.env` without quotes (see [container.env.example](data/secrets/container.env.example#L17-L25); Docker `--env-file` passes quotes literally):
        ```dotenv
        BIFROST_API_KEY=sk-bf-your-virtual-key
        # BIFROST_MCP_API_KEY=sk-bf-your-mcp-virtual-key  # Optional: separate key for /mcp (defaults to BIFROST_API_KEY)
        BIFROST_BASE_URL=http://host.docker.internal:8321/v1
        OPENAI_API_BASE=http://host.docker.internal:8321/v1
        ANTHROPIC_BASE_URL=http://host.docker.internal:8321/anthropic
        ```
     4. Point OpenCode ([opencode.json.example](data/opencode/global/config/opencode.json.example)), Claude Code ([.claude.json.example](data/claude/.claude.json.example)), or OMP ([mcp.json.example](data/omp/agent/mcp.json.example)) to Bifrost — see **[Bifrost Zero-Secret Gateway (LLMs & MCPs)](#bifrost-zero-secret-gateway-llms--mcps)** for the full walkthrough.

     *(Tip: Pass `ocd --direct` anytime to temporarily bypass Option A proxy URLs—for example, when logging into Claude Code or OMP via subscription OAuth).*

   * **Option B — Native Direct Credentials or Subscription Login:**
     * **Direct API Keys:** Uncomment `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, etc. in `data/secrets/container.env` *(passed via `--env-file`; note the agent can inspect container env vars)*.
     * **Claude Pro/Max OAuth Login:** Run `ocd --direct -a claude` (or `ccd --direct`). Claude prints a headless sign-in URL; open it in your browser and paste the auth code back into the terminal. Your session saves to `data/claude/`.
     * **OMP Subscription / OAuth Login:** Run `ocd --direct -a omp` (or `ompd --direct`) and run `/login <provider>` (or `ocd --direct -a omp -- login <provider>`), then paste the redirect URL/code from your browser. Credentials save to `data/omp/agent/agent.db`.

### 4. Launch Your Agent
```bash
# If using Bifrost Gateway (Option A), make sure the sidecar is running:
ocd gateway start

# Launch OpenCode (default), Claude Code, or OMP:
ocd
ocd -a claude
ocd -a omp

# Or launch in a specific repository:
ocd ~/projects/my-repo
ocd -a claude ~/projects/my-repo
ocd -a omp ~/projects/my-repo
```
*On first run, `ocd` builds and caches the `ocd:latest` Docker image. Every run creates a fresh container (`docker run --rm`) that is **auto-deleted on exit**, while your cached image and `data/` remain intact.*

---

## Daily Usage & CLI Reference

| Command | Description |
| :--- | :--- |
| `ocd` | Launch default agent (`opencode`, or `DEFAULT_AGENT` if set) in current directory |
| `ocd -a claude` *(or `ccd`)* | Launch Claude Code in current directory (isolated to `data/claude/`) |
| `ocd -a omp` *(or `ompd`)* | Launch Oh My Pi (OMP) in current directory (isolated to `data/omp/`) |
| `ocd ~/projects/my-app` | Launch default agent in a specific project directory |
| `ocd --sandbox .` | Disposable sandbox session: auto-deletes container on exit (like all runs) **and** skips `data/opencode/`, `data/claude/`, `data/omp/` & `cache/` mounts so nothing persists to `data/` or `cache/`. *(Does not delete the cached Docker image).* |
| `ocd --direct` | Bypass Bifrost gateway proxy URLs and virtual keys for this session (use direct API keys or Claude/OMP OAuth) |
| `ocd --allow-self` | Explicitly allow running inside or overlapping the `ocd` runner repo itself (blocked by default) |
| `ocd --rebuild` | Pull latest base image and rebuild `ocd:latest` (how you update CLI tools & add packages) |
| `ocd -- <command>` | Run another CLI/command in the current directory (e.g. `ocd -- bash`, `ocd -- git status`, `ocd -- gh pr list`) |
| `ocd <dir> <command>` | Run another CLI/command in a specific directory (e.g. `ocd ~/projects/my-app bash`, `ocd ~/projects/my-app -- --version`) |
| `ocd gateway start \| stop \| status \| logs \| ui` | Manage the Bifrost Gateway daemon and open its dashboard (`http://localhost:8321`) |
| `ocd --help` | Display CLI options and usage |

### Available CLIs & Running Custom Commands

Because the container runs with pre-authenticated `git` and `gh`, you can use it as an isolated toolbox for any pre-installed CLI:

* **AI Coding Agents:** `opencode` (default), `claude` (`-a claude` / `ccd`), `omp` (`-a omp` / `ompd`)
* **Git & GitHub:** `git`, `gh`, `ssh`
* **Languages & Package Managers:** `node`, `npm`, `npx`, `python3`, `pip`, `uv`, `uvx`, `go`
* **Build & Shell Utilities:** `bash`, `sh`, `rg` (`ripgrep`), `curl`, `jq`, `openssl`, `gcc`/`g++`/`make`

```bash
# Open an interactive shell inside the sandboxed container (pass -a omp to mount data/omp/ and OMP env)
ocd -- bash
ocd -a omp -- bash

# Run Claude Code with extra agent flags inside a sandboxed container
ocd -a claude -- --dangerously-skip-permissions

# Run pre-authenticated Git or GitHub CLI commands
ocd -- git status
ocd -- gh pr list
```

---

## Bifrost Zero-Secret Gateway (LLMs & MCPs)

Powered by [Bifrost OSS](https://github.com/maximhq/bifrost), the gateway runs as a separate host-side Docker Compose service (`ocd-bifrost-gateway` on port `8321`, defined in [bifrost/docker-compose.yml](bifrost/docker-compose.yml)). Master API keys live strictly on the host sidecar (`data/secrets/bifrost.env` or `data/bifrost/`), while the agent container receives only proxy endpoints and a spend-capped **Virtual Key** (`sk-bf-...`).

### 1. Start & Configure Upstream Keys in Bifrost
1. Copy [data/secrets/bifrost.env.example](data/secrets/bifrost.env.example) to `data/secrets/bifrost.env`, generate a setup token (`openssl rand -hex 24`), and set `BIFROST_SETUP_TOKEN` *(and optionally any upstream master LLM/MCP keys)*:
   ```bash
   cp data/secrets/bifrost.env.example data/secrets/bifrost.env
   openssl rand -hex 24   # Save into BIFROST_SETUP_TOKEN inside data/secrets/bifrost.env
   ```
2. Start the gateway and open the dashboard:
   ```bash
   ocd gateway start
   ocd gateway ui     # Opens http://localhost:8321
   ```
   On first run, paste your `BIFROST_SETUP_TOKEN` into the **"Finish setting up Bifrost"** prompt to create your admin account. *(If you edit `data/secrets/bifrost.env` while the gateway is already running, run `ocd gateway restart` so Docker recreates the container with the new env).*
3. Add upstream LLM provider keys either via `data/secrets/bifrost.env` or directly in the Bifrost Web UI.
4. In the Bifrost UI, create a **Virtual Key** (e.g. `sk-bf-...`) with your desired budget/rate limits.

### 2. Route OpenCode, Claude Code & OMP LLMs Through Bifrost
* Store your Virtual Key once in `data/secrets/container.env` (`BIFROST_API_KEY=sk-bf-...`) alongside `BIFROST_BASE_URL`, `OPENAI_API_BASE`, and `ANTHROPIC_BASE_URL` (use unquoted `KEY=value` lines for Docker `--env-file`; `docker-entrypoint.sh` automatically sets `BIFROST_BASE_URL` if unset, and forwards `BIFROST_API_KEY` into `OPENAI_API_KEY` / `ANTHROPIC_AUTH_TOKEN` for OpenCode/Claude when those base URLs are set, unless `--direct` is active).
* **OpenCode:** To expose custom or multi-provider models from Bifrost in OpenCode's `/models` picker, copy [data/opencode/global/config/opencode.json.example](data/opencode/global/config/opencode.json.example) to `data/opencode/global/config/opencode.json`:
  ```json
  {
    "$schema": "https://opencode.ai/config.json",
    "provider": {
      "bifrost": {
        "npm": "@ai-sdk/openai-compatible",
        "name": "Bifrost Gateway",
        "options": {
          "baseURL": "http://host.docker.internal:{env:BIFROST_PORT}/v1",
          "apiKey": "{env:BIFROST_API_KEY}"
        },
        "models": {
          "openai/gpt-5": { "name": "GPT-5 (via Bifrost)" },
          "anthropic/claude-sonnet-4-5": { "name": "Claude Sonnet (via Bifrost)" }
        }
      }
    }
  }
  ```
* **Claude Code:** Run `ocd -a claude` — traffic routes through `ANTHROPIC_BASE_URL` using `BIFROST_API_KEY` (via `ANTHROPIC_AUTH_TOKEN`) without storing any Anthropic master keys in Docker.
* **OMP:** Run `ocd -a omp` — OMP's built-in `bifrost` provider automatically discovers available `<provider>/<model>` models from `BIFROST_BASE_URL` (`http://host.docker.internal:8321/v1/models`) using `BIFROST_API_KEY`, with no `models.yml` needed.

### 3. Route MCP Servers Through Bifrost
Instead of giving the container `BRAVE_API_KEY`, `DATABASE_URL`, or running `npx`/`uvx` MCP servers inside the agent sandbox, let Bifrost host the MCP servers and expose them over HTTP:
1. Configure upstream MCP clients in the Bifrost UI **or** in [bifrost/config.json](bifrost/config.json) *(which pre-defines `fetch` and `brave-search` referencing `BRAVE_API_KEY` from `data/secrets/bifrost.env`)*.
2. Connect your agent to Bifrost's `/mcp` endpoint *(optionally set `BIFROST_MCP_API_KEY` in `container.env` for a separate MCP Virtual Key; otherwise it defaults to `BIFROST_API_KEY`)*:
   * **OpenCode** (`data/opencode/global/config/opencode.json`, see [opencode.json.example](data/opencode/global/config/opencode.json.example)):
     ```json
     {
       "mcp": {
         "bifrost": {
           "type": "remote",
           "url": "http://host.docker.internal:{env:BIFROST_PORT}/mcp",
           "enabled": true,
           "oauth": false,
           "headers": { "Authorization": "Bearer {env:BIFROST_MCP_API_KEY}" }
         }
       }
     }
     ```
   * **Claude Code** (copy [data/claude/.claude.json.example](data/claude/.claude.json.example) to `data/claude/.claude.json`, or run `claude mcp add --scope user --transport http bifrost http://host.docker.internal:8321/mcp --header "Authorization: Bearer $BIFROST_MCP_API_KEY"` inside `ocd -a claude`).
   * **OMP** (copy [data/omp/agent/mcp.json.example](data/omp/agent/mcp.json.example) to `data/omp/agent/mcp.json`, which mounts to `/home/agent/.omp/agent/mcp.json` and connects to `http://host.docker.internal:${BIFROST_PORT}/mcp` with `${BIFROST_MCP_API_KEY}`).

### 4. Gateway Management Commands
```bash
ocd gateway start    # Start the Bifrost Gateway daemon (:8321)
ocd gateway stop     # Stop the Bifrost Gateway daemon
ocd gateway restart  # Restart after editing bifrost/config.json or bifrost.env
ocd gateway status   # Check if gateway is running
ocd gateway logs     # Stream live gateway logs
ocd gateway ui       # Open http://localhost:8321 in your browser
```

---

## Configuring Agents (Configs, MCPs, Skills & Commands)

Each agent stores its own isolated configuration under `data/`. Starter `.example` templates sit directly inside their target folders (`data/secrets/`, `data/opencode/global/config/`, `data/claude/`, `data/omp/agent/`). None of the `data/` folders need to be pre-populated—`ocd` creates them automatically on first launch.

### 1. Editing Configs Directly
* **OpenCode global config:** Copy [opencode.json.example](data/opencode/global/config/opencode.json.example) &rarr; `data/opencode/global/config/opencode.json` (mounted to `/home/agent/.config/opencode/opencode.json`).
* **Claude Code global config:** Copy [settings.json.example](data/claude/settings.json.example) &rarr; `data/claude/settings.json` and [.claude.json.example](data/claude/.claude.json.example) &rarr; `data/claude/.claude.json` (mounted via `CLAUDE_CONFIG_DIR=/home/agent/.claude`).
* **OMP global config:** Copy [config.yml.example](data/omp/agent/config.yml.example) &rarr; `data/omp/agent/config.yml` and [mcp.json.example](data/omp/agent/mcp.json.example) &rarr; `data/omp/agent/mcp.json` (mounted at `/home/agent/.omp/agent/`). Optional custom providers/overrides go in `data/omp/agent/models.yml`.
* **Per-repo overrides:** `<repo>/opencode.json` (OpenCode), `<repo>/.mcp.json` / `<repo>/.claude/settings.json` (Claude Code), `<repo>/.omp/config.yml` / `<repo>/.omp/mcp.json` (OMP), and `<repo>/container.env` (env overrides).
* **OMP project discovery & browser notes:**
  * By default, OMP discovers project-level `.claude/`, `.codex/`, `opencode.json`, `AGENTS.md`, `CLAUDE.md`, and `<repo>/.env` (for unset env vars) unless restricted via `disabledProviders` or `mcp.enableProjectConfig: false` in `config.yml`.
  * OMP's built-in browser tool does not come with pre-provisioned Chromium/WebKit libraries inside `node:24-bookworm-slim` (and WebKit engine downloads target `~/.o2/lib/abkit`, outside `data/omp/`).

### 2. Native MCP Servers (Without Bifrost)
If you want OpenCode, Claude Code, or OMP to spawn local stdio MCP tools inside the container instead of via Bifrost, define them directly in `opencode.json`, `.claude.json`, or `mcp.json` (tool secrets go in `data/secrets/container.env`). Package downloads for `npx` MCP servers are cached in `cache/npm` across runs.

### 3. Skills, Slash Commands & Instructions (`SKILL.md`, `commands/*.md`)
OpenCode, Claude Code, and OMP all load markdown skills and slash commands—just place them in the matching agent folder:

| Type | OpenCode Path | Claude Code Path | OMP Path |
| :--- | :--- | :--- | :--- |
| **Global Skills** | `data/opencode/global/config/skills/<name>/SKILL.md` | `data/claude/skills/<name>/SKILL.md` | `data/omp/agent/skills/<name>/SKILL.md` |
| **Project Skills** | `<repo>/.opencode/skills/<name>/SKILL.md` | `<repo>/.claude/skills/<name>/SKILL.md` | `<repo>/.omp/skills/<name>/SKILL.md` |
| **Global Commands** | `data/opencode/global/config/commands/<name>.md` | `data/claude/commands/<name>.md` | `data/omp/agent/commands/<name>.md` |
| **Project Commands** | `<repo>/.opencode/commands/<name>.md` | `<repo>/.claude/commands/<name>.md` | `<repo>/.omp/commands/<name>.md` |
| **Global Instructions** | `data/opencode/global/config/AGENTS.md` | `data/claude/CLAUDE.md` | `data/omp/agent/AGENTS.md` *(and `RULES.md`)* |

* **Example Skill (`skills/git-workflow/SKILL.md`):**
  ```markdown
  ---
  name: git-workflow
  description: Branching, conventional commits, and PR guidelines. Use when committing or opening PRs.
  ---
  Never push directly to main. Use conventional commits (`feat:`, `fix:`) and open PRs via `gh pr create`.
  ```
* **Example Slash Command (`commands/review-pr.md` &rarr; invoked as `/review-pr`):**
  ```markdown
  ---
  description: Review staged git changes for bugs and security issues
  ---
  Review the staged diff (`git diff --staged`) and report critical bugs, security risks, and missing tests.
  ```

---

## Updating CLIs & Adding System Packages

* **Why versions don't auto-update on launch:** After first build, `ocd` reuses the local `ocd:latest` image for ~0.4s startups, `DISABLE_AUTOUPDATER=1` is set inside [Dockerfile](Dockerfile) so CLIs running as non-root `agent` don't attempt failing global updates, and OMP keeps `update.auto` disabled by default.
* **How to update OpenCode, Claude Code, OMP & container tools:**
  ```bash
  ocd --rebuild
  ```
  This runs `docker build --pull --no-cache` against the `node:24-bookworm-slim` Debian base image, installing the latest `opencode-ai`, `@anthropic-ai/claude-code`, `omp`, `gh`, `uv`, `go`, and system packages cleanly.
* **How to add OS packages:** The container intentionally omits `sudo`. Add Debian packages (`ffmpeg`, `postgresql-client`, etc.) to `apt-get install` in [Dockerfile](Dockerfile) and run `ocd --rebuild`.

---

## Data Persistence, Isolation & Sandbox Mode

Persistent state (secrets, configs, session histories, and gateway DB) lives under `~/ocd/data/`, while regenerable tool and runtime caches live separately under `~/ocd/cache/` (both git-ignored except `*.example` templates):

```text
~/ocd/
├── data/                           <-- Persistent state & credentials (back up this folder directly)
│   ├── secrets/                    <-- Host & container credentials (NEVER mounted as a folder)
│   │   ├── host.env                <-- Host GitHub App IDs & runner settings
│   │   ├── github-app.pem          <-- Host GitHub App RSA private key
│   │   ├── container.env           <-- Container env (Bifrost virtual key or direct API keys)
│   │   └── bifrost.env             <-- Master upstream keys for Bifrost Gateway sidecar
│   ├── opencode/                   <-- Mounted ONLY when running OpenCode
│   │   ├── global/
│   │   │   ├── config/             <-- opencode.json (+ opencode.json.example), skills, commands
│   │   │   └── state/              <-- model.json, session state, prompt history
│   │   └── projects/
│   │       └── <repo-name>-<hash>/
│   │           └── share/          <-- Scoped SQLite conversation histories & logs
│   ├── claude/                     <-- Mounted ONLY when running Claude Code (CLAUDE_CONFIG_DIR)
│   │   ├── .credentials.json       <-- OAuth tokens (`claude login`)
│   │   ├── .claude.json            <-- Theme, onboarding, user MCPs (+ .claude.json.example)
│   │   ├── settings.json           <-- Claude permissions & settings (+ settings.json.example)
│   │   └── projects/               <-- Per-repo Claude session transcripts
│   ├── omp/                        <-- Mounted ONLY when running OMP (/home/agent/.omp)
│   │   ├── agent/                  <-- config.yml, mcp.json (+ .example templates), models.yml, agent.db, sessions/
│   │   ├── marketplaces.json       <-- Registered OMP plugin marketplaces
│   │   └── plugins/                <-- installed_plugins.json, omp-plugins.lock.json, node_modules/ (plugins/cache/ uses Docker volume ocd-omp-plugins-cache)
│   └── bifrost/                    <-- Persistent Bifrost Gateway state (virtual keys, budgets, logs)
└── cache/                          <-- Regenerable tool & runtime caches (safe to skip in backups)
    ├── npm/                        <-- Global npm cache for npx tools
    ├── omp-natives/                <-- Extracted OMP native addon & tree-sitter grammars (PI_NATIVES_DIR; OMP only)
    └── projects/
        └── <repo-name>-<hash>/
            ├── cache/              <-- Isolated pip, uv, go-build caches (prevents cross-repo poisoning)
            └── go/                 <-- Isolated Go module caches and binaries
```

* **Strict Agent & Project Isolation:** Running `ocd` only mounts `data/opencode/`; running `ocd -a claude` only mounts `data/claude/`; running `ocd -a omp` only mounts `data/omp/`, the `ocd-omp-plugins-cache` Docker volume (`/home/agent/.omp/plugins/cache`, keeping staged git pack files on Linux-native ext4 so macOS `fakeowner` bind mounts don't trigger `chmod EACCES`), and `cache/omp-natives/`. None of the agents can read another agent's credentials or chat history, and each repository gets isolated dependency caches under `cache/projects/<repo-name>-<hash>/`.
* **`--sandbox` Mode:** Runs `ocd` without mounting `data/opencode/`, `data/claude/`, `data/omp/`, `ocd-omp-plugins-cache`, or `cache/`. The container auto-deletes on exit (`--rm`) and leaves zero trace in `data/`, Docker volumes, or `cache/`—ideal for auditing untrusted repositories.

---

## Backup & Device Migration

Because durable state lives under `data/` and regenerable caches live separately under `cache/`, backing up or moving to a new machine takes three steps:

1. Clone `https://github.com/EngCamp/ocd.git` to `~/ocd` on the new machine.
2. Copy `~/ocd/data/` over from your backup.
   * **No cache exclusions needed:** `data/` holds only `secrets/`, `opencode/`, `claude/`, `omp/`, and `bifrost/`—package caches, OMP native binaries (`cache/`), and OMP plugin/marketplace caches (`ocd-omp-plugins-cache` Docker volume) live separately.
   * *(Note: Per-project history folders under `data/opencode/projects/<name>-<hash>/` hash the full repository path, so keeping the same repo path on the new machine preserves session history links).*
   * *(Note: If you use OMP marketplace plugins, `data/omp/marketplaces.json`, `installed_plugins.json`, and `omp-plugins.lock.json` are preserved in `data/`, while the cached clones/files in the `ocd-omp-plugins-cache` Docker volume are not in `data/`—on a new machine, run `ocd -a omp -- omp plugin marketplace update` and `ocd -a omp -- omp plugin install <name>@<marketplace> --force` to repopulate the cache, or restore the volume directly).*
3. Re-add your shell alias (`chmod +x ~/ocd/ocd`), run `ocd gateway start` (if using Option A), and launch `ocd`.

---

## GitHub App Setup & Multi-Org Behavior

1. Create a GitHub App under your personal account or organization (**Settings &rarr; Developer settings &rarr; GitHub Apps &rarr; New GitHub App**):
   * **Webhook:** Uncheck **Active**
   * **Repository permissions:** **Contents** (`Read and write`), **Pull requests** (`Read and write`), **Issues** (`Read and write`, optional), plus any other scopes you need (avoid **Administration**)
   * **Installation scope:** If installing across multiple orgs you control, set **Where can this GitHub App be installed?** to **Any account** (or click **Make public** later under **Advanced &rarr; Danger zone**).
2. Install the App onto your account or org — choosing **Only select repositories** *(recommended)* for specific repos or **All repositories** for full org/account access — then copy the **App ID**, **App Slug**, **Installation ID** (from the installation URL), and download the private key to `data/secrets/github-app.pem`.
3. **Multi-Org Auto-Discovery:** `ocd` inspects the active repo's git remote (`git@github.com:<owner>/<repo>.git`) and queries GitHub (`GET /repos/{owner}/{repo}/installation`) using your App JWT to mint a token scoped strictly to that organization. `GH_INSTALLATION_ID` in `host.env` serves as a fallback for folders without a GitHub remote.

---

## FAQ

<details>
<summary><strong>1. Are containers or the Docker image deleted when I exit?</strong></summary>

Every run starts with `docker run --rm`, so **the container is automatically deleted on exit**, while the built **`ocd:latest` image stays cached** locally for ~0.4s startups. Passing `--sandbox` additionally skips mounting `data/opencode/`, `data/claude/`, `data/omp/`, and `cache/` so nothing persists to `data/` or `cache/`. Neither mode deletes the Docker image.
</details>

<details>
<summary><strong>2. Do OpenCode, Claude Code, and OMP auto-update on launch? How do I update them?</strong></summary>

**No.** `ocd` reuses the cached image between runs, sets `DISABLE_AUTOUPDATER=1` so non-root CLIs never fail trying to overwrite root-owned global binaries, and OMP keeps `update.auto` off by default. Run `ocd --rebuild` anytime to run `docker build --pull --no-cache` and pull the latest `node:24-bookworm-slim` base image, `opencode-ai`, `@anthropic-ai/claude-code`, `omp`, `gh`, `uv`, and `go`.
</details>

<details>
<summary><strong>3. Can the agent install packages inside a running container?</strong></summary>

* **Project/user packages (`npm install`, `npx`, `pip install --user`, `uv`, `go install`):** Yes — they write inside `/workspace`, `/home/agent/.npm`, `/home/agent/.local`, and `/home/agent/go`, which are all owned by the non-root `agent` user.
* **System-wide `apt-get install` or `npm install -g`:** Blocked at runtime *by design* because the container runs without `root` or `sudo`. Add permanent OS tools to `Dockerfile` and run `ocd --rebuild`.
</details>

<details>
<summary><strong>4. Why does <code>ocd</code> block running inside <code>~/ocd</code> unless I pass <code>--allow-self</code>?</strong></summary>

`ocd` mounts the target workspace directory into the container. Allowing `~/ocd` (or any subdirectory like `data/secrets/`, or parent directory like `~`) without `--allow-self` would expose `data/secrets/` (`github-app.pem`, `host.env`, `bifrost.env`) directly inside the sandbox.
</details>

<details>
<summary><strong>5. How do I distinguish agent data, gateway data, and caches in <code>data/</code> and <code>cache/</code>?</strong></summary>

Persistent state lives in `data/` (`data/secrets/` for env files and `.pem` key, `data/opencode/` for OpenCode configs/sessions, `data/claude/` for Claude auth/settings/sessions, `data/omp/` for OMP configs/auth/sessions/plugin registries, and `data/bifrost/` for Bifrost DB/logs/budgets), while regenerable caches live separately in `cache/` (`cache/npm/`, `cache/omp-natives/`, and `cache/projects/<repo-name>-<hash>/` for `pip`/`uv`/`go`) and the `ocd-omp-plugins-cache` Docker volume (`/home/agent/.omp/plugins/cache`, clearable anytime with `docker volume rm ocd-omp-plugins-cache`).
</details>

<details>
<summary><strong>6. Can I log into Claude Code or OMP via a subscription (OAuth) inside Docker?</strong></summary>

**Yes.** Run `ocd --direct -a claude` (or `ccd --direct`) for Claude Pro/Max, or `ocd --direct -a omp` (or `ompd --direct`) and `/login <provider>` (or `ocd --direct -a omp -- login <provider>`) for OMP so Bifrost gateway URLs don't intercept OAuth endpoints. Without a local browser, Claude prints an auth code prompt and OMP accepts a pasted redirect URL/code (`data/claude/.credentials.json` and `data/omp/agent/agent.db` persist across restarts).
</details>

<details>
<summary><strong>7. Should I store Bifrost Virtual Keys in <code>container.env</code> or directly in <code>opencode.json</code> / <code>.claude.json</code> / <code>mcp.json</code>? Can LLMs and MCPs use separate keys?</strong></summary>

* **Recommended:** Keep `BIFROST_API_KEY` (and optionally a separate `BIFROST_MCP_API_KEY`) in `data/secrets/container.env` and reference `{env:BIFROST_API_KEY}` / `{env:BIFROST_MCP_API_KEY}` (or `${BIFROST_MCP_API_KEY}` in `.claude.json` / `mcp.json`) in JSON configs. That keeps key rotation in one place and lets `ocd --direct` bypass Bifrost cleanly.
* **Hardcoding keys directly in JSON works too** (e.g. via `claude mcp add`), and config files stay git-ignored under `data/`, though `--direct` cannot strip keys hardcoded inside JSON configs.
</details>

<details>
<summary><strong>8. Why does Bifrost ask for a "Setup Token" on first launch, and why must <code>bifrost.env</code> changes recreate the container?</strong></summary>

Newer `maximhq/bifrost` images lock `/api` and the Web UI until `BIFROST_SETUP_TOKEN` is set in `data/secrets/bifrost.env` (generate one via `openssl rand -hex 24`) and pasted into the UI to create your first admin account. Because Docker freezes container env vars at creation time, plain `docker compose restart` won't reload edits to `bifrost.env` — `ocd gateway restart` runs `docker compose up -d --force-recreate` so updated secrets apply while `data/bifrost/` stays intact.
</details>

<details>
<summary><strong>9. Why does "List Models" fail with <code>HTTP 405</code> on custom OpenAI-compatible providers (like <code>deploy.com</code>) in Bifrost?</strong></summary>

Bifrost's OpenAI custom provider **appends `/v1/models`** to your `Base URL`. Including `/v1` in `Base URL` (e.g. `https://api-cdn.deploy.com/api/v1`) sends requests to `.../api/v1/v1/models`, triggering `HTTP 405`. Set `Base URL` **without** the trailing `/v1` (e.g. `https://api-cdn.deploy.com/api`) and keep allowed models as `*` (or add model IDs manually if they aren't in Bifrost's built-in catalog).
</details>

<details>
<summary><strong>10. Can I add custom Bifrost models from the <code>opencode</code> CLI?</strong></summary>

**No.** `opencode models` only lists models and `opencode providers login` only configures built-in catalog providers (`models.dev`). Custom models under `"provider": { "bifrost": { "models": { ... } } }` must be added in `data/opencode/global/config/opencode.json`.
</details>

<details>
<summary><strong>11. Do I need to restart or rebuild after editing configs?</strong></summary>

* **`opencode.json`, `.claude.json`, `settings.json`, `config.yml`, `mcp.json`, `models.yml`, or `container.env`:** No `--rebuild` needed — just exit and re-run `ocd` so the new session reads the updated config/env.
* **Bifrost UI changes:** Take effect immediately (no restart needed).
* **`data/secrets/bifrost.env` or `bifrost/config.json`:** Run `ocd gateway restart`.
* **`Dockerfile`:** Run `ocd --rebuild`.
</details>

<details>
<summary><strong>12. Can one GitHub App work across multiple organizations?</strong></summary>

**Yes.** Set **"Where can this GitHub App be installed?"** to **Any account** (or click **Make public** under **Advanced &rarr; Danger zone** — your code remains private unless installed on a repo, and no tokens can be minted without your host `github-app.pem`). `ocd` auto-detects the active repo's `installation_id` from its git remote, though each active container session is scoped to one organization at a time (use separate terminal tabs for concurrent multi-org work).
</details>

---

## Security Boundaries & Recommended Safeguards

While `ocd` isolates your host machine, autonomous agents still have write access to the mounted workspace and outbound network access:

* **Enforce Branch Protection:** Require PR reviews and CI checks before merging to `main`, and disable force pushes and deletions.
* **Strict App Scoping:** Grant your GitHub App access only to specific repositories—never select "All repositories" on sensitive orgs, and never grant `Administration` permission.
* **Set Spend Caps:** Enforce virtual-key budgets in Bifrost and monthly hard caps on upstream LLM dashboards.
* **Commit Lockfiles & Inspect Diffs:** Commit `package-lock.json`, `uv.lock`, `pnpm-lock.yaml`, and `go.sum`, and review dependency changes to guard against hallucinated package ("slopsquatting") attacks.

---

## Future Enhancements

* **Simultaneous Multi-Organization Token Routing:** Enable concurrent authentication across multiple private GitHub organizations within a single container session using Git's `credential.useHttpPath = true`, automatically routing distinct installation tokens for submodules or cross-org monorepos (`github.com/OrgA/*` and `github.com/OrgB/*`).