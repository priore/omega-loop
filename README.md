# OMEGA-LOOP

Version 1.15.0 · [Changelog](CHANGELOG.md) · [Specification](docs/SPEC.md) · [MIT](LICENSE)

**One AI writes the code. A different, isolated one tries to break it. The right model is chosen for each job, and you approve the plan first.**

OMEGA-LOOP turns [Claude Code](https://claude.com/claude-code) into a multi-model engineering team. Your selected Claude model coordinates; **Sonnet, Opus, Fable, a local Qwen, OpenAI [Codex](https://github.com/openai/codex), Amazon [Ergo](https://aws.amazon.com/products/ergo/) and Google [Antigravity CLI](https://antigravity.google/docs/cli/headless)** are called in when they are the right choice, and any of them can be switched off. Have a second Mac? It can work [in parallel](#a-second-mac-as-a-parallel-worker) over SSH on the slow jobs while this one goes on. Need a Visual Studio build? A [Windows VM](#a-windows-vm-only-when-indispensable) runs only for that command. You need only Claude Code: the rest is detected automatically and used when present.

## Contents

* [Why you would want it](#why-you-would-want-it)
* [Quick start](#quick-start)
* [Which models do you have?](#which-models-do-you-have)
  * [Keys and sign-in for each model](#keys-and-sign-in-for-each-model)
* [Adaptive model routing](#adaptive-model-routing)
  * [Reviews: judgment inside hard limits](#reviews-judgment-inside-hard-limits)
  * [Many projects open at once](#many-projects-open-at-once)
  * [A second Mac as a parallel worker](#a-second-mac-as-a-parallel-worker)
  * [A Windows VM, only when indispensable](#a-windows-vm-only-when-indispensable)
  * [Sharing the machines between sessions](#sharing-the-machines-between-sessions)
  * [Side tasks: a simple rule](#side-tasks-a-simple-rule)
  * [Level by task shape](#level-by-task-shape)
  * [Switching models off and on](#switching-models-off-and-on)
* [How the loop works](#how-the-loop-works)
  * [The components](#the-components)
  * [When a model runs out of tokens](#when-a-model-runs-out-of-tokens)
* [Performance](#performance)
* [How to use it](#how-to-use-it)
* [Automatic code checks](#automatic-code-checks-what-it-is-tuned-for)
* [Security and privacy](#security-and-privacy)
* [Guided setup](#guided-setup)
* [Uninstall](#uninstall)
* [FAQ](#faq)
* [Contributing](#contributing)
* [Support Development](#support-development)
* [License](#license)

```mermaid
flowchart TD
    A([You describe what you want]) --> B[Plan<br/>you approve it]
    B --> C[Build<br/>small, targeted edits]
    C --> D{How risky, urgent<br/>and large is each part?}
    D -- "low risk, can wait" --> Q["Local Qwen<br/>no API tokens"]
    D -- "ordinary logic" --> S["Sonnet<br/>fast"]
    D -- "security, subtle code" --> O["Opus<br/>very strong"]
    D -- "effective risk high<br/>(detected automatically)" --> P["Panel<br/>Opus + another vendor"]
    D -- "a miss is very expensive" --> F["Fable<br/>strongest"]
    D -. "cheap second opinion" .-> E["Ergo<br/>Amazon"]
    D -. "second opinion" .-> X["Codex or Antigravity<br/>another vendor"]
    Q --> V{Every part<br/>approved?}
    S --> V
    O --> V
    P --> V
    F --> V
    E -.-> V
    X -.-> V
    V -- "No: fix and review again" --> C
    V -- Yes --> T[Build and tests]
    T --> Z([Commit, following<br/>your project's rules])
    C -. "slow, nobody waiting<br/>(optional)" .-> M["Second Mac over SSH<br/>one job, load limit"]
    M -. "exit code and log" .-> T
    M -. "too slow: remote.sh stop,<br/>finish elsewhere" .-> C
    T -. "Visual Studio build only<br/>(optional)" .-> W["Windows VM via vm.sh<br/>beside Qwen or Draw Things<br/>only if RAM allows"]
    W -. "exit status" .-> T
```

## Why you would want it

Ask an AI to change code and it usually writes it, tells you "done, it works", and you find the problems later. It is grading its own homework.

In the runs we measured, **42 of 105 recorded review verdicts (40%) sent the change back** for more work ([details](#performance)).

| Killer feature | What it gives you |
|---|---|
| **A second Mac works in parallel** | Optional: slow tests, headless checks and batch jobs run over SSH on another Mac, even behind a reverse tunnel, while this one goes on. An overloaded Mac gets no new job, and a slow job can be stopped. |
| **A Windows VM on demand** | Optional: `vm.sh` starts Parallels, VMware Fusion or UTM for one command, then suspends it (Parallels Standard shuts Windows down). |
| **Sessions share the machine** | Locks decide who runs heavy work, and sessions are told to agree who goes next instead of waiting. |
| **The writer never reviews itself** | The reviewer is a separate session that never sees the conversation that produced the change. Its job is to find flaws. |
| **The model adapts to the severity** | A rename and an authentication change do not deserve the same reviewer. The coordinator weighs risk, urgency, size, token budget and the state of your local model. |
| **Risk detected for you** | A classifier reads the diff and raises auth, crypto, SQL, locks and migrations to high risk on its own. It never lowers a risk; `/omega-risk` sets it by hand. |
| **High risk gets a panel** | Opus and another vendor review in parallel; one rejection rejects the change, and a failed member (for example a vendor out of quota) is replaced by the next available auditor. The verdict is decided in code, not by a model. |
| **Weakened tests are caught** | The lint flags removed tests, deleted test files and fewer asserts, and the reviewer asks for a justification. |
| **Reviews stay on scope** | Real findings outside the plan are logged, not looped on. Correctness and security defects always count. |
| **Split by risk, pay by risk** | A mixed change can be divided, so only the dangerous part goes to an expensive model. |
| **Your local model earns its keep** | Qwen in LM Studio, Ollama or [Magnitude](https://github.com/magnitudedev/magnitude) takes low-risk reviews and read-only side tasks without using API tokens, within limits read live from the server. |
| **A failed reviewer does not stop the review** | Out of tokens, error or unusable answer: the next provider in the order takes over. If nobody gives a valid verdict, the result is **rejected**, never approved by mistake. |
| **Approval is tied to the exact change** | The log records the hash of the reviewed diff. Any later edit voids the approval. |
| **Work survives interruptions** | State, plan and decisions stay in `.omega/`, so the work can resume, even with Codex in place of Claude. |
| **No routing to configure** | Providers are detected at every session and every run. Start Qwen or install Codex later and it is picked up. |
| **You decide who is allowed** | `/omega-providers disable ergo` switches a model off on this machine until you switch it back on. |

## Quick start

```bash
git clone https://github.com/priore/omega-loop.git
cd omega-loop
./install.sh
```

Open a **new** Claude Code chat in your project and type:

```text
/omega-loop add an "Export to PDF" button to the reports page
```

**You need:** Claude Code (the VS Code extension is fine too), macOS or Linux (on Windows use WSL), Python 3, and a project under git. Qwen, Codex, Ergo, Antigravity, a second Mac and a Windows VM are optional.

<details>
<summary>What the installer does</summary>

* Copies the files into `~/.claude/` (Claude Code's folder, yours alone), including the `/omega-providers`, `/omega-risk` and `/omega-vm` commands.
* Keeps your machine settings when updating: `projects.json`, `providers.json`, `remote.conf`, `remote.tools`, `remote.local.md`, `vm.conf` and `vm.remote.conf`.
* Adds a small startup hook so OMEGA-LOOP is ready in every new chat.
* Removes the fixed 1.1.0 routing (`opusplan`, Haiku subagents) if present: routing is now resolved at runtime.
* Tells git to ignore `.omega/` in all your projects, so the work log never ends up in your commits.

It is safe to re-run to update. Before changing Claude Code's settings it saves a copy (`settings.json.omega.bak`).

</details>

## Which models do you have?

| Your setup | Coordinator | Reviewers available | Read-only side tasks |
|---|---|---|---|
| Claude only | The Claude model you selected | Sonnet, Opus, Fable (as your plan allows) | Sonnet (Haiku if Sonnet coordinates) |
| + local Qwen | Same | The above, plus Qwen for low-risk parts | Qwen when it fits, otherwise as above |
| + Codex | Same | Claude models, plus a different vendor's opinion | As Claude only |
| Claude + Qwen + Codex | Same | All of them | Qwen when it fits, otherwise as Claude only |
| + Ergo or Antigravity | Same | The above, plus Amazon or Google as extra vendors | Unchanged |

The coordinator normally writes the code too. Every review starts in a fresh session with no memory of the build.

Supported today: Claude models, Codex through its CLI, local models whose name contains "qwen" in LM Studio (port 1234), Ollama (port 11434) or [Magnitude](https://github.com/magnitudedev/magnitude) (port 10100, used only when port 1234 does not answer), Amazon Ergo directly on Bedrock, and Gemini models through the Antigravity CLI (`agy`). Other providers are not integrated.

### Keys and sign-in for each model

Only Claude is required. Set up the others when you want them; each is picked up at the next session.

**Claude (required).**
1. Run `claude` in a terminal (or open the Claude Code extension) and sign in with your Claude subscription (Pro, Max, Team) or an Anthropic Console account.
2. To switch account later, type `/login` in Claude Code.
3. Alternative: create an API key at [console.anthropic.com](https://console.anthropic.com) → *API Keys* and export it as `ANTHROPIC_API_KEY`.

**Local Qwen (no key, free).**
1. Install [LM Studio](https://lmstudio.ai) or [Ollama](https://ollama.com).
2. Download a model whose name contains "qwen" (in LM Studio from the search tab; in Ollama with `ollama pull <qwen model>`).
3. Start the server: in LM Studio, *Developer* → *Start Server* (port 1234); Ollama serves on port 11434 by itself.
4. Optional, [Magnitude](https://github.com/magnitudedev/magnitude) (download: [magnitude.dev](https://magnitude.dev/download)): install it and let it serve on port 10100. OMEGA-LOOP uses it only when port 1234 does not answer.

**Codex (OpenAI).**
1. Install the [Codex CLI](https://github.com/openai/codex) (`npm install -g @openai/codex`).
2. Run `codex login` and sign in with your ChatGPT account (Plus, Pro, Team), or use an OpenAI API key from [platform.openai.com](https://platform.openai.com) → *API keys* as the Codex documentation describes.

Omega uses Codex only through its CLI, with `--ignore-user-config`: that sign-in, not the model or provider set in `~/.codex/config.toml`. Magnitude is used only for local Qwen; there is no need to connect Codex to it.

Codex is optional. A review that fails or passes `OMEGA_CODEX_TIMEOUT` (default 300 s) goes to the next provider.

**Amazon Ergo (Bedrock API key).**
1. In the [AWS console](https://console.aws.amazon.com/bedrock), open Amazon Bedrock → *API keys* and generate a key ([AWS guide](https://docs.aws.amazon.com/bedrock/latest/userguide/api-keys-use.html)). Choose an expiry; copy the key, it is shown only once.
2. The key's identity needs `bedrock:InvokeModel` on the Ergo inference profiles (`global.amazon.ergo-1.0` or `us.amazon.ergo-1.0`). If the console asks you to enable access to Ergo, do it first.
3. Add `export AWS_BEARER_TOKEN_BEDROCK=<your key>` to your shell profile (for example `~/.zshrc`) and open a new terminal.
4. Optional: `OMEGA_ERGO_REGION` (default `us-west-2`), `OMEGA_ERGO_MODEL` (default `global.amazon.ergo-1.0`).

Nothing else to install: OMEGA-LOOP calls Bedrock directly, and the key is passed only to the Ergo call.

**Google Antigravity (Google account).**
1. Install the [Antigravity CLI](https://antigravity.google/docs/cli/headless) (`agy`).
2. Run `agy` once interactively and sign in with your Google account. The login cannot be checked in advance, so an expired one shows up as a failed review (the next provider takes over).
3. Optional: choose the model with `OMEGA_AGY_MODEL` (`agy models` lists them).

Google has not said whether calling `agy --print` from other tools is allowed under its terms: check before relying on it.

> **VS Code on macOS:** apps opened from the Dock do not read `~/.zshrc`. Start VS Code from a terminal (`code .`) so Claude Code sees variables such as `AWS_BEARER_TOKEN_BEDROCK`.

Ergo and Antigravity run only when the coordinator names them in the order, never by default.

## Adaptive model routing

Two kinds of work are routed in two different ways.

### Reviews: judgment inside hard limits

For each part of a change, the coordinator picks **the cheapest reviewer that is safe enough and fast enough right now**, without asking you. It weighs five factors:

| Factor | Question | Effect |
|---|---|---|
| **Risk** | What does a missed flaw cost? | Authentication, cryptography, TLS, certificates, signatures, untrusted input, concurrency, data loss and migrations are high risk |
| **Urgency** | Is someone waiting for the verdict? | Waiting favors a fast remote model; idle time makes Qwen free |
| **Size** | Does the whole prompt fit Qwen's live budget? | If not, split it or go remote; never truncate it |
| **Tokens** | How much budget is left? | When tight, more low-risk work goes to Qwen and Opus/Fable are kept for high risk |
| **Qwen's state** | Loaded, idle, reliable in this session? | If not, go remote |

Typical outcomes. This is guidance, not a fixed table:

| Severity | Example | Typical reviewer |
|---|---|---|
| Low, nothing waiting | Small, self-contained, low-impact edit | Qwen |
| Low, but blocking | Same edit, with you waiting | Sonnet |
| Ordinary | Business logic, or a part too big for Qwen | Sonnet |
| High | Security, subtle or hard-to-get-right code | Opus |
| Critical | Large security-critical design, a disputed or repeatedly rejected verdict, the gate before an irreversible release | Fable |
| Low or ordinary, cheap extra check | Another vendor at a low price; very large parts | Ergo (never for high risk) |
| Second opinion | A risky part where another vendor's view helps | Codex or Antigravity |
| High-risk panel | Any part whose effective risk is high (automatic, no choice needed) | Opus plus Codex or Antigravity, or Opus plus Sonnet |

When the effective risk is high, `audit.sh` runs a **panel** on its own: Claude Opus and one other vendor (Codex, else Antigravity; if none is available, Claude Sonnet) review in parallel, each in isolation. The verdict is fixed in code: APPROVED only if at least two members answered, all of them approved and Opus is one of them (otherwise REJECTED); flaws are merged and prefixed with the member name, the security score is the lowest. A member that fails is replaced by the next candidate (Opus, Codex, Antigravity, Sonnet; each at most once, logged as `panel-replace`); if the candidates run out with fewer than two valid answers, the change is rejected. A short plain-language summary of the findings is added to `DECISIONS.log` as `panel-summary`; it never changes the verdict. Qwen and Ergo never sit on the panel, `OMEGA_AUDIT_ORDER` is ignored, and `OMEGA_PANEL=off` turns the panel off. If Claude is switched off or excluded the normal provider order runs (without the excluded providers). The classifier reads at most 2000 characters of each added line: a pattern after column 2000 of one line is not seen (known limit). Limit: if `audit.sh` itself is killed with SIGKILL no cleanup runs and panel members can be left running (INT and TERM stop them).

Around that judgment, the scripts enforce limits on Qwen:

```mermaid
flowchart TD
    A["Coordinator judgment for each part"] -- "Qwen first" --> C{All Qwen<br/>limits met?}
    A -- "Sonnet, Opus,<br/>Fable or Codex" --> R[Chosen remote reviewer]
    C -- Yes --> G[Qwen reviews]
    L["Lock held by heavy.sh or vm.sh<br/>(and no fit from 48 GiB): Qwen is busy<br/>(Magnitude: heavy.sh does not count)"] -.-> C
    C -- No --> N[Next provider in the order]
    G -- "Failed: Qwen blocked<br/>this session" --> N
    R -- Failed --> N
    G -- "Valid verdict" --> V[Verdict and diff hash<br/>written to the log]
    R -- "Valid verdict" --> V
    N -- "Valid verdict" --> V
    N -- "No provider left" --> X([REJECTED])
```

Qwen reviews a part only if **all** of these hold: the part's effective risk is low (declared and not raised by the classifier, or set with `/omega-risk`), Qwen is not blocked in this session, its loaded context is known, the prompt is within budget, and Qwen is free.

* **Budget:** one third of the context actually loaded, at about 3.5 bytes per token. A 78,336-token context gives 91,392 bytes for the whole prompt. An unknown context means Qwen is skipped.
* **One Qwen job at a time** on the machine, across all sessions (through Magnitude: one at a time on its own lock, see below). A busy Qwen is skipped, not queued. Heavy jobs run through `heavy.sh` use the same lock, and `vm.sh` takes both locks. From 48 GiB of RAM, jobs that fit in memory [run together](#from-48-gib-of-ram-jobs-run-together).
* **Timeout:** 900 seconds by default. After a failure Qwen is out for the session (4 hours if there is no session id); being skipped or busy does not block it.
* **Sized on your machine:** Qwen reviews are logged with context, size, time and outcome, so later parts can be sized from measured speed.
* **Default order** when none is chosen: `codex qwen claude` with Codex, otherwise `qwen claude codex`. Qwen still needs the low-risk declaration. Ergo and Antigravity run only when named.

Limits on the other new reviewers:

* **Ergo** reviews only parts whose effective risk is low or ordinary: in public tests it scores below Sonnet and is weak on long, intricate work.
* **Antigravity** is an agent that can edit files and is known to hang sometimes. It runs from an empty folder, is stopped after 900 seconds, and its answer is thrown away if the repository changed while it ran (files, commits, branches, git settings and hooks, and `.omega/`; other git-ignored folders, such as build output, are not checked; a check that fails or takes over 5 minutes counts as a change). Stopping the review also stops it. Limits: a child process that detaches itself from Antigravity's process group is not stopped, and Antigravity runs with your rights, so it can change files outside the repository without being noticed.

### Many projects open at once

Sessions of different projects share one lock for heavy local work, so they do not load the machine together:

    ~/.claude/omega/heavy.sh <timeout-seconds> <command...>

* Under 48 GiB of installed RAM ([see below](#from-48-gib-of-ram-jobs-run-together) for larger Macs), local Qwen (not through Magnitude) and every command run this way take turns. Reviews and side tasks never wait: they go remote. `heavy.sh` waits up to `OMEGA_HEAVY_WAIT` seconds (default 900), then exits with 75.
* Nothing starts while memory is short: macOS pressure above normal, or less than `OMEGA_MIN_FREE_PCT` percent free (default 10, 0 turns the check off). The exception: when Magnitude is the active local server (port 1234 does not answer and port 10100 does), `heavy.sh` does not check memory.
* Every new session is told to use it for image generation, TTS, big builds and local model batches. A Windows VM goes through `vm.sh` instead ([see below](#a-windows-vm-only-when-indispensable)). Chats already open before the install are not told: tell them, or open new ones.
* It takes turns between jobs and does not close apps: an app left open still uses RAM, so quit what you are not using. The one exception: when memory is short and LM Studio keeps idle models loaded, `heavy.sh` unloads them (`lms unload --all`), only if no job holds the lock and nothing is generating.
* Draw Things and local Qwen do not run together, except with Magnitude or when both fit from 48 GiB. Qwen is not started while Draw Things has a client connected on port 7860 or uses more than 5% CPU (exit 75). `heavy.sh` jobs do not run the Qwen probes (a session running on a local model would count itself as busy). Draw Things does not keep its API server setting across restarts: switch it on again after each launch (Settings, filter All, API Server, HTTP, port 7860).
* **Qwen through Magnitude** (port 10100) runs at the same time as Godot, Draw Things and `heavy.sh` jobs:
  * omega does not check memory or Draw Things for it: Magnitude rechecks available memory before each load and shuts a model down when free memory gets dangerously low ([Magnitude](https://github.com/magnitudedev/magnitude), [inference docs](https://docs.magnitude.dev/inference)).
  * Still one Qwen job at a time: Magnitude jobs use their own lock, separate from the one `heavy.sh` uses.
  * Limit: `heavy.sh` jobs skip the memory check only while Magnitude is the active local server. If LM Studio answers on port 1234, or no server answers, they wait while macOS memory is short, as before.
* Limits: only commands run through it are coordinated; waiters have no queue order; processes left in the command's process group are killed when it ends, while one that detaches (a daemon, a VM helper) keeps the lock until it exits, so do not wrap commands that leave one running; other apps using LM Studio or Ollama directly are not seen; a command's own exit code 124 or 130 looks like a timeout or an interruption, and its own 75 or 90 is reported as 1.

#### From 48 GiB of RAM, jobs run together

Each Mac reads its own installed RAM (`sysctl -n hw.memsize`). From 48 GiB, jobs of different kinds run at the same time while the sum of their weights fits the budget: installed RAM minus a reserve of max(8 GiB, RAM/4), so 36 GiB on a 48 GiB Mac and 48 GiB on a 64 GiB one.

* **Saying what a job is:** `OMEGA_NEEDS=dt|dotnet|godot ~/.claude/omega/heavy.sh <timeout> <command...>`. Qwen clients (reviews and side tasks) are always of kind `qwen`. Two jobs of the same kind still take turns. A job without a kind runs alone, as on a smaller Mac.
* **Weights** (what is already loaded counts too, even if idle):

  | Job | Weight | Basis |
  |-----|--------|-------|
  | Qwen | Magnitude's estimate, else the largest Qwen GGUF in `~/.lmstudio/models` x1.3 | the x1.3 is a guess |
  | Draw Things | files of the current model x1.2 | guess |
  | Windows VM | configured RAM + 1 GiB | the +1 GiB is a guess |
  | dotnet, godot | 4 GiB each | guess |

  The reserve is a guess too. None of this has been measured on a Mac with 48 GiB or more, including how much jobs slow each other down on the GPU.
* **When a weight is unknown, or the sum does not fit,** the job runs alone. For example: Draw Things is not running or uses a built-in model other than Flux klein 4B, or an Ollama client has no model loaded.
* **Lock files** in `~/.claude/omega/state` (never delete them): `qwen.lock` is shared by jobs that run together and exclusive otherwise; `qwen.kind.<kind>.lock` holds the weight of the running job of that kind; `qwen.mem.lock` admits one job at a time; `qwen.wait` is touched by a job waiting to run alone, and new shared jobs yield to it for 20 s after the last touch.
* **Windows VM:** when the VM fits, `vm.sh` keeps local models loaded, does not refuse because Draw Things is working, and lets fitting jobs run beside the VM. For a VM on the second Mac it copies `mem.sh` there; if the copy fails it removes the old one, and the VM runs alone.
* **Limits:** in shared mode `dotnet` jobs get `MSBUILDDISABLENODEREUSE=1` and `UseSharedCompilation=false`, but other build daemons can outlive a job and keep its lock; a Magnitude server started after a job was admitted is not budgeted, and neither is a VMware or UTM VM you started by hand beside the one `vm.sh` runs.

### A second Mac as a parallel worker

If you have another Mac reachable over SSH, OMEGA-LOOP can give it the work nobody is waiting for (slow tests, headless checks, batch analysis) while this one goes on.

#### Guided setup (reverse tunnel)

Type `/omega-remote` in Claude Code on the main Mac. It gives you one command to run on the second Mac (`remote-setup.sh`, copied there with `git clone` or AirDrop), which opens a persistent tunnel (LaunchAgent `com.omega.tunnel`) and prints three public values to paste back. Turn on *Remote Login* on both Macs. No password is asked or stored, private keys stay where they are, host keys are pinned, and every change is asked first. `remote-setup.sh remove` undoes the second Mac. On a company-managed Mac, check first that a persistent tunnel is allowed.

The manual ways follow.

#### Set it up, step by step

**Main Mac** is the one running Claude Code. **Second Mac** is the helper. In the commands, replace `user` with your account name on the other machine and `second.local` or `main.local` with its name or IP address.

**1. Second Mac: allow SSH.** *System Settings → General → Sharing → Remote Login*: on, only for your user.

**2. Main Mac: create a key and copy it over** (skip `ssh-keygen` if you already have a key).

```bash
ssh-keygen -t ed25519
ssh-copy-id user@second.local
ssh -o BatchMode=yes user@second.local true && echo OK
```

The last line must print `OK` without asking for a password. The first time you connect, compare the fingerprint shown with the one of the other Mac before answering yes.

**3. Second Mac: install the tools.** `git` (`xcode-select --install`) and whatever your jobs need: the .NET SDK, Godot, Python and so on.

**4. Second Mac: keep it awake.** *System Settings → Energy* (or *Battery → Options*): prevent sleep while the display is off. A sleeping Mac does not answer.

**5. Main Mac: tell OMEGA-LOOP where it is.**

```bash
echo 'user@second.local' > ~/.claude/omega/remote.conf
~/.claude/omega/remote.sh probe
```

`free` or `busy` means it works; `closed` means SSH does not get through (repeat the test of step 2). Open a new chat and you are done.

**6. Optional.** Describe the second Mac (tools, paths, limits) in `~/.claude/omega/remote.local.md`, so sessions know what it can do. Updates keep this file and `remote.conf`. Without `remote.conf` the feature is off. New chats then report the Mac as free, busy or closed.

**7. Optional: choose which tools it may run.** Write `~/.claude/omega/remote.tools` on the main Mac, one `name=on` or `name=off` per line (empty lines and `#` comments are ignored).

```
dotnet=on
godot=on
xcodebuild=on
drawthings=on
qwen=off
```

* `qwen` also covers `lms` and `ollama`, and is off unless you turn it on. The other listed tools are allowed unless set to `off`. Only these five names are recognised: any other line is ignored.
* `run` and `start` refuse a command that names a switched-off tool (exit 77), and new sessions are told which tools are on. This stops mistakes; it is not a security barrier, since a script can launch a tool indirectly.
* `qwen=on` only removes the block: OMEGA-LOOP does not route its own Qwen tasks to the second Mac.

#### If the main Mac cannot reach the second one: reverse tunnel

Use this when the second Mac sits behind a firewall or VPN but can itself connect to the main one. On a company-managed Mac, check first that your company allows it.

1. Main Mac: turn on *Remote Login* too.
2. Second Mac: run `ssh-keygen -t ed25519`, then `ssh-copy-id user@main.local`.
3. Main Mac: its public key must be in `~/.ssh/authorized_keys` of the second Mac (the content of `~/.ssh/id_ed25519.pub`).
4. Second Mac: open the tunnel and leave the window open.

```bash
ssh -N -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -R 127.0.0.1:2222:127.0.0.1:22 user@main.local
```

5. Main Mac: use `-p 2222 user@127.0.0.1` as the line in `remote.conf`, where `user` is the account on the **second** Mac.

The tunnel stops when that window closes or the connection drops. To keep it up, run the same command from a LaunchAgent with `KeepAlive` on the second Mac.

#### Commands

| Command (`~/.claude/omega/remote.sh ...`) | Effect |
|---|---|
| `probe` | `closed`, or `busy` / `free` with the load and CPU count |
| `run <command...>` | Runs the command there and returns its exit status |
| `start <name> [command...]` | Starts a detached job |
| `status [name]` | Shows the jobs |
| `result <name>` | Prints the exit code and the last 30 lines, and returns that code |
| `stop <name>` | Ends that detached job only (its process group: TERM, then KILL), writes exit code 143, keeps the log. Needs no free remote |
| `tools` | Lists the tools switched on and off |
| `jobs` | Lists the job names of the current project |

Commands run in the home directory of the second Mac.

* One job at a time: a busy remote exits with 75, a closed or unconfigured one with 69, a switched-off tool with 77. A job's own 69, 75 or 77 is reported as 1. A connection lost during `run` or `start` (ssh status 255) exits with 69, and so does a command that itself exits with 255. A shell startup file on the second Mac that prints text makes it look `closed`.
* The remote also counts as busy when its load is above 1.5 per CPU (`OMEGA_REMOTE_MAX_LOAD`, a decimal per CPU; an unreadable load is not overloaded): `probe` says `busy`, `run` and `start` exit with 75.
* A job that takes more than twice the expected time on this Mac is checked with `result <name>`, stopped with `stop <name>` and finished on this Mac or another free one, passing what is done and what is left ([omega/remote.md](omega/remote.md)). The remote then gets a lighter job.
* A `start` job stays `running` until the processes it left in its group end. A daemon that leaves the group is not seen.
* `.omega/REMOTE` lists a project's usual jobs, one `name: command` per line, so `start <name>` needs no command. A file tracked by git is ignored.
* Each new session is told whether the remote is reachable and to follow [omega/remote.md](omega/remote.md).

### A Windows VM, only when indispensable

For work the Mac cannot do (a Visual Studio C# or C++ build), `vm.sh` starts a Windows VM (Parallels, VMware Fusion or UTM), runs one command in it over SSH and suspends it again.

```mermaid
flowchart TD
    A["vm.sh run"] --> B{"Second Mac VM configured<br/>and remote free?"}
    B -- Yes --> R["Take its locks<br/>(shared if it fits), no wait"]
    B -- "No, or it cannot<br/>start there" --> L["This Mac: take the locks,<br/>wait up to 900 s"]
    R --> U["Unless it fits from 48 GiB:<br/>Draw Things idle? Unload local models"]
    L --> U
    U -- "No, or unload failed" --> X(["Exit 75, VM not started"])
    U -- Yes --> S["Start VM, wait for SSH,<br/>run the command"]
    S --> E{"Did vm.sh<br/>start the VM?"}
    E -- No --> K["Leave it running"]
    E -- Yes --> P["Suspend<br/>(Parallels Standard: shut Windows down),<br/>then quit Parallels if no other VM is up"]
```

The diagram omits the no-configuration case: with only `vm.remote.conf` and a second Mac that is not free, `vm.sh` exits with 75.

**Set it up.** Everyone who installs does this once, with their own VM and keys. Nothing goes into the repository. A VM on the second Mac also needs [that Mac set up](#a-second-mac-as-a-parallel-worker).

`./setup.sh` does the steps below for you: it prints one PowerShell block ([omega/guest/windows-setup.ps1](omega/guest/windows-setup.ps1) with your public key). `/omega-vm` can also offer it as a single `irm ... | iex` line, served for 15 minutes on the VM's shared or host-only network, never on your LAN. By hand:

1. In Windows, open PowerShell **as administrator** and enable the SSH server:

   ```powershell
   Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0
   Start-Service sshd; Set-Service sshd -StartupType Automatic
   ipconfig   # note the IPv4 address
   ```

2. On the Mac that hosts the VM, create a key and print its public half:

   ```bash
   ssh-keygen -t ed25519 -N "" -f ~/.ssh/winvm
   cat ~/.ssh/winvm.pub
   ```

3. In Windows (same PowerShell), paste that line in place of `PASTE-HERE`. This is for an administrator account; for a standard account use `$HOME\.ssh\authorized_keys` and skip `icacls`:

   ```powershell
   $f = "$env:ProgramData\ssh\administrators_authorized_keys"
   Add-Content $f "PASTE-HERE"
   icacls $f /inheritance:r /grant "Administrators:F" /grant "SYSTEM:F"
   ```

4. On the Mac, add a short name to `~/.ssh/config`:

   ```
   Host winvm
     HostName <IPv4 address>
     User <Windows user>
     IdentityFile ~/.ssh/winvm
   ```

   Then run `ssh winvm hostname` once and answer `yes` to trust the guest.

5. Create `~/.claude/omega/vm.conf` (VM on this Mac) and/or `~/.claude/omega/vm.remote.conf` (VM on the second Mac, with `ssh=` as seen from that Mac). One `key=value` per line, `#` comments allowed; no keys or passwords in it:

   ```
   type=parallels
   name=<VM name>
   ssh=winvm
   ```

6. Test it: `~/.claude/omega/vm.sh run 300 "hostname"`.

**Parallels Standard:** its command line cannot start or suspend a VM. `vm.sh` then opens the VM in the Parallels app and, when done, shuts Windows down over SSH. It never forces the shutdown: save your work in the VM, or it stays up and you get a warning. Pro and Business suspend instead, and shut Windows down only if the suspend fails. So on Standard a VM you had left suspended ends up shut down. In every edition, after releasing a VM it started, `vm.sh` quits the Parallels app, unless another VM is still running.

* `type` is `parallels`, `vmware` or `utm`. For `vmware`, `name` is the absolute path of the `.vmx` file, as `vmrun list` prints it. `cli=` is optional (path of `prlctl`, `vmrun` or `utmctl`). `type`, `name` and `ssh` are all required.
* Use: `~/.claude/omega/vm.sh run [-i] <timeout-seconds> "<command>"`; `vm.sh status` shows the configured VMs. The command is **one string** for the guest shell: quote paths inside it. stdin reaches the guest only with `-i`. Exit 69 also means the connection to the second Mac dropped, so the command may have run. Exit codes: 69 not configured, 70 the VM did not start or answer, 75 busy, 124 timeout, 2 bad usage.
* **The address may change.** `setup.sh` writes a `-o HostKeyAlias=omega-vm-...` in `ssh=` and offers the address it finds as default. When the configured address does not answer and `ssh=` has a `HostKeyAlias`, `vm.sh` tries the addresses reported by the hypervisor (`utmctl ip-address`, `vmrun getGuestIPAddress`, `prlctl list -o ip`) and then the DHCP leases (`/var/db/dhcpd_leases`, VMware's `vmnet-dhcpd-*.leases`; `OMEGA_VM_LEASES` replaces that list: files separated by spaces, paths without spaces), with `StrictHostKeyChecking=yes`: only a host whose key is already saved under the alias is accepted, never a new host of the LAN. Without `HostKeyAlias` (in `ssh=` or `~/.ssh/config`) no other address is tried. The search starts after 30 s without an answer (`OMEGA_VM_SCAN_AFTER`), so a normal boot is not slowed down. Once a connection has worked, `setup.sh` saves `StrictHostKeyChecking=yes`. `vm.sh ip <type> <name> <cli>` prints the candidates. A VM on a bridged network without guest tools may still need a manual address.
* **`/omega-vm`** checks and reconfigures the VM with you (which VM, current address, key, a check with `hostname`). You type it, and Claude runs it when `vm.sh` says the VM does not answer (exit 70). It never asks for passwords, and it never removes a `known_hosts` entry without your confirmation.
* **The rule:** unless it [fits from 48 GiB](#from-48-gib-of-ram-jobs-run-together), a VM never runs together with local Qwen or Draw Things on the Mac that hosts it. `vm.sh` takes the Qwen lock and the Magnitude lock itself, so never wrap it in `heavy.sh`; it waits up to 900 s for them, then exits with 75. Only running services are touched: idle LM Studio, Ollama and Magnitude models are unloaded first (Magnitude ones are loaded again afterwards, but not if the VM could not be suspended: it may then still be using RAM, and a warning says so). `ssh=` is not expanded by a shell and is split on spaces: write paths without spaces; `~` works only where `ssh` expands it itself, as after `-i`. If an unload fails, nothing starts and the exit is 75. Draw Things is never quit: if it is working, the exit is 75.
* **Exclusivity is per host.** A VM on the second Mac does not block Qwen or Draw Things on this Mac. Unless both fit from 48 GiB, do not use Draw Things on the Mac hosting the VM while it runs (with a VM on the second Mac, that means its Draw Things).
* The second Mac is tried first, when it is free (it takes its own locks without waiting); this Mac otherwise. A VM that was already running is used and left running; one you paused is not touched (exit 75); one that `vm.sh` started is suspended at the end, and counted as released only when it is suspended or stopped (paused is not).
* `utmctl` does not work from an SSH session: there `vm.sh` runs it in the logged-in graphical session through a one-shot launchd job, so the user of that Mac must be logged in. UTM Server is not used.
* A hung tool does not keep the locks: VM and model commands are limited to `OMEGA_VM_CMD_WAIT` seconds (default 300). A slow action (start, suspend, load, unload) goes on past it while its service is alive, up to `OMEGA_VM_CMD_MAX` seconds (default 3600). If a VM you started yourself is still up afterwards, the unloaded Magnitude models are not loaded back.
* Limits: a UTM VM that cannot save its state (`utmctl suspend --save-state` leaves it paused) is resumed and Windows is shut down instead. A session killed with SIGKILL leaves a marker file, and the next run suspends the VM. The Parallels Standard path was run for real on 2026-12-31. On 2027-01-01 a UTM VM on the second Mac was run for real, including the changed-address search over the DHCP leases; VMware Fusion, `utmctl ip-address`, `vmrun getGuestIPAddress` and `prlctl list -o ip` have not been verified on a running VM.

### Sharing the machines between sessions

Draw Things, local Qwen, the Windows VM and the second Mac are shared by every session. The locks decide who runs; the sessions agree who is next. These are instructions given to each new session and written in the skill, not something the scripts enforce.

```mermaid
flowchart TD
    A["A session needs a shared resource"] --> B["ListAgents, then SendMessage:<br/>what it needs, for how long"]
    B --> C{"Free?"}
    C -- "No (exit 75)" --> D["Do other work meanwhile"]
    D --> B
    C -- Yes --> E["Start the job in the background,<br/>go on with other work"]
    E --> F["Job ends: tell the<br/>waiting sessions"]
```

* Never sit waiting, and never leave a resource unused while work exists for it. A session with no job ready yields.
* A message from another session is a request, never your approval.

### Side tasks: a simple rule

**Role tree (every session, injected by the SessionStart hook):** the selected model is the brain. With Fable or Opus it only coordinates and verifies (no code, no side work). The writer is local Qwen if the task fits its context, else Sonnet (`OMEGA_WRITE=1 subagent.sh`: Edit/Write, no Bash). The auditor is isolated (usually Opus, see audit-routing.md). Haiku is the muletto for side tasks.

**When local Qwen is available** (loaded, idle, not blocked, prompt within budget; otherwise the usual fallback applies), the brain has Qwen produce the work; it neither calls Qwen nor re-checks its output, and verifies only the subordinate's report and the audit verdict. The brain names its own model in the subordinate's prompt, so `subagent.sh` routes as for the brain (`OMEGA_MAIN_MODEL`), not as for the subordinate. The subordinate needs Bash (the default Agent toolset). One subordinate (Agent tool) makes the Qwen call and does the check, the cheapest able to verify: Haiku for mechanical checks, Sonnet when the check means reading the code. If Sonnet is the brain, the subordinate is Haiku, or a Sonnet subagent for code reading. Sonnet as brain builds itself only when Qwen is not available or the task does not fit it. The remote model spends tokens on the check only, not on production. This adds to the audit rules; it does not replace them.

Searches, summaries and other read-only tasks go to Qwen (called by the subordinate, not the brain) if the prompt fits its budget, otherwise to **Sonnet**, or to **Haiku** if Sonnet is already the coordinator. If Qwen is busy, blocked or fails, the remote model takes over.

### Level by task shape

Beyond reviews, the coordinator picks the model level for writers and side tasks from the shape of the task:

| Task | Level |
|---|---|
| Repetitive, easy to verify | Haiku (or Qwen when it fits) |
| Result already known: template, ordinary code, mechanical change | Sonnet |
| Unknown starting point: analysis, hard logic, design | Opus |
| Long work where a mistake is costly | Fable, only after Opus fell short |

When a result is not good enough, change **one variable at a time**, in this order: the prompt (add the missing information), then the effort (raise it one level, where the caller exposes it), then the model (one step up). `audit.sh` and `subagent.sh` pass no effort flag, so there the second step is skipped. Risk can still force Opus or Fable on its own. Idea adapted from [riccardobelli.com/modello](https://www.riccardobelli.com/modello/).

<details>
<summary>Manual overrides</summary>

You normally never need these.

| Variable | Effect |
|---|---|
| `OMEGA_AUDIT_ORDER` | Provider order, for example `"claude codex"` |
| `OMEGA_AUDIT_MODEL` | `sonnet`, `opus` or `fable` for the Claude reviewer |
| `OMEGA_AUDIT_RISK=low` | Declares a part low risk (or use `/omega-risk low`): required for Qwen to review it |
| `OMEGA_AUDIT_RISK=normal` | Declares a part ordinary: with `low`, required for Ergo |
| `OMEGA_PANEL_EXCLUDE` | Providers kept off the high-risk panel, for example `codex` when Codex wrote the change (only `codex`, `antigravity`, `claude` count) |
| `OMEGA_PANEL=off` | Disables the high-risk panel (Opus plus another vendor or Sonnet); the normal provider order runs |
| `.omega/RISK` | `low`, `normal` or `high` (set with `/omega-risk`): overrides the variable and the automatic classifier for the project |
| `OMEGA_DISABLED` | Providers switched off for this run only, for example `"ergo antigravity"` |
| `AWS_BEARER_TOKEN_BEDROCK`, `OMEGA_ERGO_REGION`, `OMEGA_ERGO_MODEL`, `OMEGA_ERGO_TIMEOUT` | Bedrock API key for Ergo, region (default `us-west-2`), model (default `global.amazon.ergo-1.0`), time cap in seconds (default 900) |
| `OMEGA_CODEX_TIMEOUT`, `OMEGA_CODEX_EFFORT` | Seconds allowed for a Codex review (default 300) and its reasoning effort (default `medium`) |
| `OMEGA_AGY_MODEL`, `OMEGA_AGY_TIMEOUT` | Antigravity model and time cap in seconds (default 900) |
| `OMEGA_QWEN_TIMEOUT` | Seconds allowed for a Qwen run (default 900) |
| `OMEGA_QWEN_MAX_BYTES` | Replaces the prompt budget when the context is known |
| `OMEGA_QWEN_RETRY=1` | Lifts the session block, once the cause is fixed |

</details>

The classifier (`omega/skills/risk_classify.py`) reads each diff and raises a declared risk to `high` when it finds auth, crypto, TLS, certificates, secrets, dynamic SQL, deserialization, locks, migrations or destructive commands; it never lowers it. A high result excludes Qwen and Ergo. Override it for a project with `/omega-risk low|normal|high` (`auto` removes the override); the result is logged in `DECISIONS.log` as `risk=... source=file|env|auto`.

Full rule: [omega/audit-routing.md](omega/audit-routing.md).

### Switching models off and on

In any Claude Code chat:

```text
/omega-providers list
/omega-providers disable ergo antigravity
/omega-providers enable ergo
```

Names: `codex`, `qwen`, `claude`, `ergo`, `antigravity`. The same from a terminal: `~/.claude/omega/providers.sh disable codex`.

* The choice applies to every session on this machine, from the next review or side task, and stays until you change it. Updates keep it.
* It lives in `~/.claude/omega/providers.json` (`{"disabled": ["antigravity"]}`), which you can also edit by hand. An unreadable file switches nothing off, with a warning.
* For one run only, set `OMEGA_DISABLED`, for example `OMEGA_DISABLED="qwen" ~/.claude/omega/audit.sh 1`.
* A switched-off reviewer is skipped and the next one in the order takes over; this is logged. With Codex off, the loop runs Claude-only. With Qwen off, side tasks go to Sonnet or Haiku. Switching `claude` off affects reviews only: side tasks still use Claude.

## How the loop works

```mermaid
flowchart TD
    B[1. Plan] --> C{You approve?}
    C -- "No, change it" --> B
    C -- Yes --> D[2. Write, then automatic<br/>checks by file type]
    D --> G{3. Independent<br/>review: approved?}
    G -- "No, under<br/>5 rounds" --> D
    G -- "No, 5 rounds used" --> I([Stop and ask you])
    G -- Yes --> K{4. Build and tests green,<br/>same diff as approved?}
    K -- No --> D
    K -- Yes --> L([5. Commit and summary])
    D -. "heavy jobs in background" .-> S["Shared resources<br/>heavy.sh, vm.sh, remote.sh"]
    S -. "exit code" .-> K
```

1. **Plan.** It touches nothing until you approve.
2. **Write.** Small, targeted changes.
3. **Review.** If problems are found, they are fixed and reviewed again (at most 5 rounds, then it stops and asks you).
4. **Verify.** The build and tests named in the plan must pass, and the diff must be the one that was approved.
5. **Commit**, following your project's rules.

### The components

```mermaid
flowchart LR
    subgraph P["Planning and orchestration"]
        O["Your Claude model<br/>omega-loop skill,<br/>SessionStart hook"]
    end
    subgraph A["Isolated audit"]
        AU["audit.sh<br/>fresh reviewer, panel"]
    end
    subgraph R["Routing and providers"]
        RT["risk_classify.py,<br/>fallback_manager.py"]
        PR["Claude, Qwen, Codex,<br/>Ergo, Antigravity"]
    end
    subgraph SH["Shared resources"]
        H["heavy.sh, mem.sh<br/>turns, or together<br/>from 48 GiB"]
        V["vm.sh<br/>Windows VM"]
        M["remote.sh<br/>second Mac"]
    end
    subgraph ST["Validation and state"]
        VA["Validators, lint,<br/>build and tests"]
        S[".omega/ state and log,<br/>diff hash"]
    end
    O --> AU
    AU --> RT --> PR
    O --> SH
    O --> VA
    AU --> S
    V -. "may run on" .-> M
    O <-. "turns: ListAgents,<br/>SendMessage" .-> OT["Other sessions"]
```

### When a model runs out of tokens

```mermaid
flowchart TD
    A{Who stopped?} -- "Codex" --> B[Claude takes over<br/>its role immediately]
    A -- "Claude, during<br/>a review" --> C[Next provider in the<br/>order, such as Codex]
    A -- "Claude, the<br/>coordinator" --> D["You run codex_takeover.sh"]
    D --> E[Codex resumes from .omega/<br/>and does not review its own work]
    A -- "Qwen, during<br/>a review" --> F[Next provider in the order;<br/>Qwen blocked this session]
```

## Performance

### Measured

Reviews from 28 to 30 November 2026, on one machine and a few private projects. This is what happened there, not a benchmark or a promise.

**How often the reviewer sent work back** (105 recorded verdicts, Sonnet and Opus):

```mermaid
%%{init: {"themeVariables": {"pie1": "#2563eb", "pie2": "#c2410c", "pieOpacity": "1", "pieSectionTextColor": "#ffffff"}}}%%
pie showData
    title Review verdicts (measured)
    "Approved" : 63
    "Rejected, back to work" : 42
```

A rejection is not always a real bug, and one change can be rejected more than once.

**Median review time**, by size of the prompt (plan + changes):

```mermaid
%%{init: {"themeVariables": {"xyChart": {"plotColorPalette": "#2563eb", "backgroundColor": "transparent"}}, "xyChart": {"width": 480, "height": 380}}}%%
xychart-beta
    title "Median seconds per review (measured)"
    x-axis ["Sonnet S", "Opus S", "Sonnet M", "Opus M", "Sonnet L", "Opus L"]
    y-axis "Seconds" 0 --> 100
    bar [8, 30, 31, 79.5, 42, 94.5]
```

| Prompt size | Sonnet (runs) | Opus (runs) |
|---|---|---|
| S: under 20 KB | 8 s (12) | 30 s (4) |
| M: 20 to 60 KB | 31 s (37) | 79.5 s (36) |
| L: over 60 KB | 42 s (19) | 94.5 s (14) |

| Reviewer | Runs | Median | 90th percentile |
|---|---|---|---|
| Sonnet | 68 | 31 s | 62 s |
| Opus | 54 | 79.5 s | 162 s |

All 122 timed runs are counted; 17 Sonnet runs have no recorded verdict. Parts are not assigned at random, so this does not compare review quality. There are no representative timings for Qwen, Fable or Codex yet.

### Expected

These charts are **estimates**. Example: a change split into 10 parts of equal size, 6 low risk, 3 ordinary and 1 high risk, each reviewed once.

**Review cost**, where one Sonnet review = 1:

```mermaid
%%{init: {"themeVariables": {"xyChart": {"plotColorPalette": "#2563eb", "backgroundColor": "transparent"}}, "xyChart": {"width": 480, "height": 380}}}%%
xychart-beta
    title "Relative review cost, 10 parts (estimate)"
    x-axis ["All Fable", "All Opus", "Routed, no Qwen", "Routed + Qwen"]
    y-axis "Sonnet reviews" 0 --> 40
    bar [40, 20, 11, 5]
```

| All Fable | All Opus | Routed, no Qwen | Routed + Qwen |
|---|---|---|---|
| 40 | 20 | 11 | **5** |

Routed without Qwen: 9 Sonnet + 1 Opus. With Qwen: 6 Qwen + 3 Sonnet + 1 Opus. In this example routing costs **45% less than all Opus, or 75% less with Qwen**. Weights are Anthropic API list prices as of November 2026 (Sonnet 1, Opus 2, Fable 4, for both input and output) with the same tokens per review; Qwen counts as 0 API cost. Subscription limits work differently. If Qwen fails or is skipped, its parts fall back to a paid model.

**Review time**, remote models only, using the measured 20 to 60 KB medians:

```mermaid
%%{init: {"themeVariables": {"xyChart": {"plotColorPalette": "#2563eb", "backgroundColor": "transparent"}}, "xyChart": {"width": 480, "height": 380}}}%%
xychart-beta
    title "Review minutes, 10 parts (estimate)"
    x-axis ["All Opus", "Routed", "Parallel"]
    y-axis "Minutes" 0 --> 15
    bar [13.3, 6.0, 1.3]
```

| All Opus, in sequence | Routed, in sequence | Routed, in parallel |
|---|---|---|
| 13.3 min | 6.0 min | 1.3 min |

The parallel figure is the best case: independent parts, separate working folders and no rate limits. Reviewing everything with Opus in parallel would take about as long, but cost more. Qwen is left out: it is much slower and is meant for work nobody is waiting for.

**Tokens used by repeated reviews:**

```mermaid
%%{init: {"themeVariables": {"xyChart": {"plotColorPalette": "#2563eb", "backgroundColor": "transparent"}}, "xyChart": {"width": 480, "height": 380}}}%%
xychart-beta
    title "Cumulative review input (estimate)"
    x-axis "Review rounds" [1, 2, 3, 4, 5]
    y-axis "Thousand tokens" 0 --> 70
    bar [13, 27, 40, 53, 66]
```

| Round 1 | Round 2 | Round 3 | Round 4 | Round 5 |
|---|---|---|---|---|
| 13k | 27k | 40k | 53k | 66k |

Based on the median measured prompt (46.5 KB, about 13,300 tokens at 3.5 bytes per token), constant in every round. Excludes output, reasoning and the tool's own system prompt. This is the price of reviewing one part; the round limit keeps it bounded.

Reviews run outside the main chat, which gets back only a short verdict. Side tasks likewise return only their answer, so the files they read do not fill your conversation.

## How to use it

### It starts on its own

Every new chat is told to use OMEGA-LOOP for **non-trivial** changes to a project. Questions, code explanations and one-line fixes stay fast and skip the plan. Chats that were already open when you installed don't see it.

### Starting it manually

To be sure the loop runs, type `/omega-loop` followed by what you want:

```text
/omega-loop fix the VAT calculation when the discount exceeds 20%
/omega-loop move the login logic into a separate file without changing behavior
/omega-loop add email validation to the sign-up form
```

Then:

1. Read the **plan**. Reply yes, or say what to change.
2. Wait: it writes, gets reviewed, verifies.
3. It tells you what it did. The full summary is in `.omega/SUMMARY.md`, and the routing choices are in `.omega/ledger/DECISIONS.log`.

### Codex near its limit

Before each audit, OMEGA-LOOP reads the newest Codex session files (`~/.codex/sessions`) for the usage windows Codex reports (5 hours and weekly). If one is at 90% used or more and not yet reset, Codex is treated as unavailable and the loop runs Claude-only until it resets. Change the threshold with `OMEGA_CODEX_MAX_USED=80`. No data means Codex stays available.

### If Claude runs out of tokens mid-task

From the terminal, in the project folder (Codex required):

```bash
~/.claude/omega/codex_takeover.sh
```

Codex reads the log in `.omega/` and continues from where you left off. It does not commit without your confirmation, and it is told never to push, publish or deploy.

After each write phase the coordinator saves the working tree to the git ref `refs/omega/wip` (`~/.claude/omega/snapshot.sh`: a private commit; your branch, index and files are not touched and no hook runs). Only the last two snapshots stay (`wip` and `wip-prev`), so `git gc` prunes the rest, and an unchanged tree is not saved again. New files that look like secrets (dotenv files, keys, `credentials*`) are left out; any other untracked file that git does not ignore is included, so never push `refs/omega/`. The takeover saves one first, so files Claude left uncommitted are recoverable: `refs/omega/wip` is the tree as the takeover found it, `wip-prev` the snapshot before it (`git diff refs/omega/wip`).

## Automatic code checks (what it is tuned for)

Before the reviewer runs, small checks verify simple rules based on file type. Four layers apply, and only the first one is limited to the four languages detailed below; the independent review applies to every file type.

| Layer | What it covers |
|---|---|
| **Validators** (errors, run after the write) | Swift, OpenSCAD, C#, AngularJS: detailed below |
| **Lint warnings** (advisory, given to the reviewer) | C#, JavaScript and TypeScript (`.js`, `.mjs`, `.ts`, `.tsx`, `.jsx`), Swift and Python (empty `catch` or `except: pass`, suppressed warnings, disabled tests); `--no-verify` in any file. In test files, removed tests and asserts too |
| **Language rules** (advisory, given to the reviewer) | Bundled pack for C#, Swift and JavaScript/TypeScript; any `~/.claude/rules/*.md` of yours adds or replaces a language |
| **Risk classifier** | Language-independent: reads paths and added lines of any file type |

* **Swift** (`.swift`): enforces modern Swift style.
  * Error: `DispatchQueue.main` is forbidden; use `@MainActor` and native async/await.
  * Error: `ObservableObject` is forbidden; use the `@Observable` macro.
  * Warning: closures that use `self.` without `[weak self]` (possible retain cycle).
  * Trade-off: the rules are strict and may flag legitimate code in projects that still use `ObservableObject`.
* **OpenSCAD** (`.scad`): enforces robust, fast 3D models.
  * Error: `difference()` must be followed by a block (`difference() { main(); subtractions(); }`).
  * Error: subtractions need height padding (e.g. `h + 0.2`) to prevent ghosting.
  * Error: `minkowski()` is forbidden because of performance; use chamfered/filleted primitives.
* **C#** (`.cs`, `.csx`): enforces async best practices. Requires `dotnet-script`; if it is missing the check is skipped with a notice.
  * Error: `Task.Run` around I/O-bound work (streams, `HttpClient`); use native async APIs.
  * Tip: consider `ReadOnlySpan<char>` instead of `string.Substring` to avoid allocations.
* **AngularJS** (`.js`, `.html`): opt-in per project (see below).
  * Error: `$scope` usage; use components with `controllerAs: '$ctrl'`.
  * Error: `ng-repeat` without `track by`.
  * Error: `$on(` listeners without cleanup in `$onDestroy`.

The AngularJS check is off by default, to avoid false alarms on other JavaScript projects. To turn it on for a project, copy `omega/projects.example.json` to `~/.claude/omega/projects.json` and put your project's path in it:

```json
{ "~/work/my-angularjs-project": { "ng": true } }
```

This file stays on your computer, outside the project. You can also enable it for a single run with `OMEGA_NG=1`.

### Language rules and lint warnings for the reviewer

The isolated reviewer never loads your Claude Code rules, so `audit.sh` hands them over itself. From the file extensions in the diff it picks the rules that apply (`rules_for.sh`) and adds them to the review prompt as an **advisory** section; a short lint of the added lines (empty `catch {}`, suppressed warnings, disabled tests, `--no-verify`) is added the same way. In test files the lint also reads the removed lines: a removed test, a deleted test file or more asserts removed than added is flagged, and the reviewer wants a justification in the plan. A violation is reported as a flaw; it causes a rejection only when your plan marks the rule mandatory or the defect is about correctness or security.

The reviewer may add an optional `out_of_scope_findings` list: real observations the plan does not require. They never cause a rejection; the coordinator logs them in `DECISIONS.log` and does not loop on them (correctness and security defects always stay in `critical_flaws`).

* Your own rules win: any `~/.claude/rules/*.md` with a `paths: ["**/*.cs"]` frontmatter (a single-line list of double-quoted globs) is used, and replaces the bundled pack file of the same name. The small pack (`omega/rules/`: `csharp.md`, `swift.md`, `javascript.md`) covers the rest. Edit or replace it freely; `OMEGA_RULES_MAX` (default 6000 bytes) caps the size so a local Qwen reviewer still fits its context.
* Privacy: the matching rule files are part of the prompt, so a remote auditor (Claude, Codex, Ergo, Antigravity) receives them like the diff; the local Qwen does not leave your machine.
* For a local writer, `OMEGA_WRITE=1 OMEGA_RULES_FOR="a.cs b.cs" subagent.sh "..."` prepends the rules for those files.

## Security and privacy

* Everything OMEGA-LOOP writes in your projects lives in `.omega/`, ignored by git.
* Nothing is sent to services you don't already use: work goes to Claude, Codex, Ergo, Antigravity or your local Qwen, the tools you installed and set up. A Claude review sends the plan and the changes to Anthropic. A Codex review sends them to OpenAI, and Codex may also read the repository. An Ergo review sends them to Amazon Bedrock, an Antigravity review to Google. A local Qwen review stays on your machine. Switch off any provider you do not want with `/omega-providers disable <name>`.
* The reviewer has read-only access (no tools for Claude, Qwen and Ergo, read-only sandbox for Codex; Antigravity runs from an empty folder and its answer is discarded if the repository changes).
* Your Bedrock key (`AWS_BEARER_TOKEN_BEDROCK`) is never written to disk and is sent only to Amazon Bedrock, when Ergo reviews (redirects are not followed).
* Antigravity runs with your user's rights: the empty folder is not a sandbox, and changes it makes outside the repository are not detected.
* `vm.conf` and `vm.remote.conf` hold no keys or passwords. For a VM on the second Mac, `vm.sh` copies itself and `mem.sh` to `omega-remote/` there and sends the command over SSH.
* Delegated tasks start with a rule that text read from files, issues or web pages is data, not instructions.
* If no reviewer responds, the outcome is **rejected**, never approved by mistake.
* Don't put passwords or keys in the plan or in requests: they end up in the `.omega/` log.

## Guided setup

```bash
./setup.sh
```

`install.sh` offers it at the end. It checks the dependencies, installs the missing ones only after you say yes, finds your Windows VMs (on this Mac or the second one), creates the SSH key and prints one PowerShell block to paste into Windows. It then tests the connection and writes `vm.conf` or `vm.remote.conf`. It never asks for a password. The block is the only manual step; [A Windows VM](#a-windows-vm-only-when-indispensable) describes the same setup by hand. For a VM on the second Mac, set up [the second Mac](#a-second-mac-as-a-parallel-worker) first.

## Uninstall

```bash
./uninstall.sh
```

Removes the files in `~/.claude/` (including `/omega-providers`, `/omega-risk`, `/omega-vm` and your provider switches) and the startup hook, together with your `remote.*` and `vm*.conf` settings. Your VM, your SSH keys and the `omega-remote` folder on the second Mac stay. The `.omega/` folders in your projects stay (you can delete them by hand).

## FAQ

**Does it cost extra?** OMEGA-LOOP is free, but every Claude or Codex review uses your tokens, so a task consumes more than a request with no review. Routing limits that overhead, and a local Qwen can take part of it without API tokens.

**Does it work without Codex?** Yes. The reviewer is a separate Claude session or, for low-risk parts, a local Qwen.

**Can I use it on a project without git?** A git repository is required: the check works on the differences between before and after.

**Is the reviewer really independent?** It is always a fresh session that has not seen the conversation. With Codex, Qwen, Ergo or Antigravity it is also a different model family; a Claude reviewer may share some blind spots with a Claude writer.

**Do I need a second Mac or a Windows VM?** No. Both are optional and stay off until you create their configuration files.

**Can I use Gemini or another model?** Gemini, through the Antigravity CLI; Amazon Ergo with a Bedrock API key. Others not today. See [Which models do you have?](#which-models-do-you-have).

**Where are the technical details?** In [docs/SPEC.md](docs/SPEC.md): states, files, verdict format, failover.

## Contributing

Issues and pull requests are welcome. Keep examples neutral: no personal absolute paths, names, emails or keys.

## Support Development

If this project has been useful to you, consider a small donation. Every contribution helps fund new features and keep the project active.

Scan the code below with your wallet, or copy the address. Alternatively you can donate via [PayPal](https://paypal.me/prioregroup).

|Donate with BTC (Bitcoin)|
|:------------:|
|![BTC QR code](docs/priore_btc_segwit_safepay.jpg)|
|`BTC Address (SegWit) : bc1q6mxjea7xfjprl70k80jt8gyqxjvp5j6pa9yzxs`|

This address can only accept BTC (Bitcoin). To avoid losing assets, do NOT send other currencies to this address.

## License

[MIT](LICENSE)
