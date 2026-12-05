# delegate — hand tasks to other models from Claude Code

`/delegate <task>[, use <model-key>]` hands work to an external model over any OpenAI-compatible endpoint. Two modes:

- **Agent mode** (default for code tasks): the delegate model runs as a coding agent ([aider](https://aider.chat)) in your repo — it reads and edits files itself. Claude only relays the task and verifies the diff, so Claude-side token use stays small; the heavy lifting burns the delegate provider's (cheap/free) tokens.
- **Ask mode** (single-shot): prompt in, text out. For questions and text generation. Claude inlines the needed context, which costs Claude tokens — prefer agent mode for anything that touches files.

## Install

```bash
mkdir -p ~/.claude/skills
cp -r delegate ~/.claude/skills/
chmod +x ~/.claude/skills/delegate/run.sh
curl -fsSL https://pi.dev/install.sh | sh                  # agent backend (see below)
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshenv   # so Claude Code's shell finds installed tools
```

Requires `curl` and `jq` (`brew install jq`).

## Agent backends

Agent mode uses the first installed of **pi → opencode → aider** (force one with `DELEGATE_AGENT=pi|opencode|aider`):

- **[pi](https://pi.dev)** (recommended): minimal, token-efficient full agent — explores, edits, runs commands; respects your repo's `CLAUDE.md`/`AGENTS.md` and `.agents/skills`. Provider config is generated per-run in an isolated dir, so your global pi setup is untouched. Install: `curl -fsSL https://pi.dev/install.sh | sh`
- **[opencode](https://opencode.ai)**: batteries-included full agent (LSP, etc.). Config injected per-run via env; permission overrides via `DELEGATE_OC_PERMISSION` (default allows edit+bash). Install: `curl -fsSL https://opencode.ai/install | bash`
- **[aider](https://aider.chat)**: single-pass fallback (no agent loop). `DELEGATE_EDIT_FORMAT` (default `diff`), `DELEGATE_AGENT_TIMEOUT` (per-call seconds). Install: `curl https://aider.chat/install.sh | sh` (not pip — Homebrew Pythons refuse under PEP 668)
- **Custom**: `DELEGATE_AGENT_CMD=<executable>` receives `<task> [files...]` with `OPENAI_API_BASE`, `OPENAI_API_KEY`, `DELEGATE_MODEL` in env.

## API keys — put them in `~/.zshenv`, not `~/.zshrc`

Claude Code runs shell commands in a **non-interactive** shell, which for zsh sources only `~/.zshenv`. Keys in `~/.zshrc` work in your terminal but are invisible to Claude Code. Env vars only — never hardcode keys in files:

```bash
# in ~/.zshenv
export DAHL_API_KEY="..."      # minimax / kimi
export GEMINI_API_KEY="..."    # only for the commented-out gemini-api line
```

## Usage

```
/delegate make the investor avatar open their profile page, use minimax   ← agent mode (edits files)
/delegate summarize the tradeoffs of approach A vs B, use kimi            ← ask mode (text back)
```

Direct:

```bash
~/.claude/skills/delegate/run.sh agent minimax "add a --verbose flag" src/cli.py
~/.claude/skills/delegate/run.sh gemini "write a haiku about mutexes"
~/.claude/skills/delegate/run.sh gemini -i design.png "extract colors, spacing, typography"   # vision
echo "very long prompt" | ~/.claude/skills/delegate/run.sh kimi
```

Multi-model pipelines: chain via files — e.g. gemini (vision) extracts a design spec to `/tmp/spec.md`, then `run.sh agent minimax "implement the spec" --read /tmp/spec.md` (extra args pass through to aider), with Claude reviewing the diff at the end.

## Adding a model — one line, any endpoint

Append to `models.conf`; each model can have its own base URL and key env var. Works in both modes immediately.

```
key|base_url|model_id|api_key_env
```

Helpers: `run.sh list` (configured keys), `run.sh models <key>` (live ids on that endpoint).

## Configured models (July 2026)

| key     | model id                 | endpoint                          |
| ------- | ------------------------ | --------------------------------- |
| minimax | `MiniMaxAI/MiniMax-M2.7` | inference.dahl.global (default)   |
| kimi    | `moonshotai/Kimi-K2.6`   | inference.dahl.global             |
| gemini      | `gemini-4-neon-high`            | Google AI subscription via `agy` |
| gemini-max  | `gemini-4-neon-xhigh`           | Google AI subscription via `agy` |
| gemini-fast | `gemini-4-hydrogen-high`        | Google AI subscription via `agy` |

**`agy` entries (Dec 2026):** a `base_url` of `agy` runs the Antigravity CLI instead of an HTTP endpoint, so it bills the Google AI subscription (no key; the 4th field is `-`). These are **ask mode only** (sandboxed in a temp dir; `-i` images are copied in). Env: `DELEGATE_AGY_FLAGS`. The old API route is kept commented out as `gemini-api`.

## Works with delegate-skills

Coding work for Gemini and Codex goes through [amElnagdy/delegate-skills](https://github.com/amElnagdy/delegate-skills) (`agy-delegate`, `codex-delegate`) with fleet lanes in `~/.config/delegate-skills/config.json` — `gemini`, `gemini-hard`, `gemini-review`, `gemini-fast`, `codex`, `codex-hard`, `codex-review`, `codex-fast`, `codex-visual`. This skill covers what those don't: single-shot questions, image questions, pipelines, and the dahl-hosted models.

`glm` (`zai-org/GLM-5.2`) is commented out — dahl lists it "coming soon" but the endpoint doesn't serve it; uncomment when `run.sh models glm` shows a GLM id.

## Notes

- Bearer auth assumed. `<think>…</think>` reasoning blocks are stripped from ask-mode output (`DELEGATE_KEEP_THINK=1` keeps them).
- Agent-mode extra args after the task: existing file paths are attached to the delegate's context; anything else passes through to the backend CLI (e.g. `--thinking high` for pi). Always review with `git diff` — and commit/stash before delegating so the diff shows only the delegate's work.
- Other env overrides: `DELEGATE_CONF` (alternate registry), `DELEGATE_TIMEOUT` (ask-mode seconds, default 300).
