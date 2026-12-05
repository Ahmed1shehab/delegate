---
name: delegate
description: Hand a task to another model and fold the result back in. Routes Gemini/Codex coding work to the upstream agy-delegate/codex-delegate skills via fleet lanes; handles single-shot questions, image questions, multi-model pipelines, and dahl-hosted models (minimax, kimi) itself. Use whenever the user asks to delegate, offload, or hand off a task to another model, or names a model key such as gemini, codex, minimax, or kimi — even casually ("ask kimi what it thinks", "let gemini do this").
argument-hint: <task> [, use <model-key>]
disable-model-invocation: true
---

# Delegate a task to another model

Task: $ARGUMENTS

The point of delegating is that the *delegate* spends the tokens and does the work — your job is thin orchestration. Every file you read or paste into a prompt defeats the purpose, so stay minimal.

## Route first

| The task is… | Use |
|---|---|
| **Coding work for Gemini or Codex** (creates/changes files) | The upstream skill with a fleet lane — see below. Not `run.sh`. |
| A question / text generation / image analysis (no file edits) | **Ask mode** here (`run.sh`) |
| Coding work for **minimax** or **kimi** (dahl) | **Agent mode** here (`run.sh agent`) |
| A chain of models | **Pipelines** here |

### Gemini and Codex coding work → lanes

Load `agy-delegate` (Gemini) or `codex-delegate` (Codex) and follow its loop (brief → dispatch → review → you commit), passing `--lane <name>` to its relay. Lanes live in `~/.config/delegate-skills/config.json` (edit with `delegate-setup`); explicit flags override them.

| Lane | Model | When |
|---|---|---|
| `gemini` | Orchestrator (Neon) | Default for "use gemini" / "delegate to agy" |
| `gemini-hard` | Neon XHigh | Hardest reasoning, tricky bounded fixes |
| `gemini-review` | Neon XHigh, read-only | Reviews / second opinions |
| `gemini-fast` | Hydrogen High | Routine: boilerplate, tests, renames |
| `codex` | gpt-6.2-astra, high | Default for "use codex" |
| `codex-hard` | gpt-6.2-astra, xhigh | Hard problems, large migrations |
| `codex-review` | gpt-6.2-astra, xhigh, read-only | Reviews / second opinions |
| `codex-fast` | gpt-6.2-sol, medium | Routine work |
| `codex-visual` | gpt-6.1-terra, high | Work from screenshots/images |

Neon currently beats Carbon (Dec 2026), so no lane uses Carbon. If `agy models` shows a newer Carbon, tell the user so they can decide whether to switch.

## Ask mode (single-shot: prompt in, text out)

**Model key:** the one named in the task ("use kimi"), else `gemini`. Keys: `bash ~/.claude/skills/delegate/run.sh list`. Gemini keys (`gemini`, `gemini-max`, `gemini-fast`) run on the Google AI subscription through `agy`, sandboxed in a temp dir so they can't touch the repo.

The model sees only your prompt — no repo access. Inline what it needs (file contents, constraints, expected output format), send, then review the reply critically before integrating it; external output can be wrong or subtly hallucinated.

```bash
bash ~/.claude/skills/delegate/run.sh <key> "$(cat <<'PROMPT'
...self-contained prompt...
PROMPT
)"
```

Vision: attach one image with `-i` — e.g. `run.sh gemini -i /tmp/design.png "extract a full design spec"`.

## Agent mode (minimax / kimi on dahl only)

The model runs as a coding agent in the current directory. Backend is auto-detected — pi or opencode give a real agent loop; aider is the single-pass fallback. Force one with `DELEGATE_AGENT=pi|opencode|aider`. Gemini keys are refused here — use the `gemini*` lanes above.

**Task fit — check before delegating.** Agent mode excels at greenfield and well-bounded changes. Before delegating something described as "new", spend one cheap check (a `ls`/glob of the target path, not file reading): if substantial existing code is already there, the task is really a surgical edit — tell the user delegation fits it poorly and either do it yourself or narrow the delegate's scope. Tiny edits cost more to delegate than to just do: if the user names a model anyway, run it, but note the trade-off in one sentence.

1. Do NOT read source files or restate the change in detail. Pass the user's task through nearly verbatim, adding only facts you already have. Hand the delegate its files upfront as extra args after the task. Keep it away from large generated/translation files (`.arb`, lockfiles).

   ```bash
   bash ~/.claude/skills/delegate/run.sh agent <key> "<task text>" [known-file-paths...]
   ```

2. Verify cheaply: `git diff --stat`, then the project's analyzer/linter or a targeted test. Only read diffs if something looks wrong — then fix forward.

   **Attribution requires isolation.** If `git status --porcelain` shows pre-existing changes, snapshot them first (`git diff > /tmp/pre_delegate.diff`) and compare after — never assume a diff line is the delegate's.

3. Report: what changed, which model did it, verification result.

## Pipelines (multi-model flows)

Pass intermediate results through files, never through your own context:

```bash
bash ~/.claude/skills/delegate/run.sh gemini -i /tmp/design.png "extract spec..." > /tmp/spec.md
# then implement with a lane, naming /tmp/spec.md in the brief (codex-delegate --lane codex, or agy-delegate --lane gemini)
```

Your role stays senior review at the end: gates + `git diff`, targeted fixes only.

## Errors

- `$VAR is not set`: Claude Code's shell is non-interactive, so exports in `~/.zshrc` are invisible — the user must put them in `~/.zshenv` (see README.md). Don't ask them to paste keys into chat.
- Unknown/retired model id: `run.sh models <key>` lists live ids (for gemini keys it runs `agy models`); update `models.conf` or the lane.
- Backend not installed: relay the install command from the error message.
