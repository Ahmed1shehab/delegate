---
name: delegate
description: Delegate a task to an external model over an OpenAI-compatible API — either as a coding agent that edits files itself, or as a single-shot Q&A — and fold the result back into the current work. Use whenever the user asks to delegate, offload, or hand off a task to another model, or names a configured model key such as minimax, kimi, or gemini — even casually ("ask kimi what it thinks", "let minimax write this").
argument-hint: <task> [, use <model-key>]
disable-model-invocation: true
---

# Delegate a task to an external model

Task: $ARGUMENTS

The point of delegating is that the *delegate* spends the tokens and does the work — your job is thin orchestration. Every file you read or paste into a prompt defeats the purpose, so stay minimal.

**Model key:** use the one named in the task ("use kimi"), else default `minimax`. Keys: `bash ~/.claude/skills/delegate/run.sh list`.

**Mode:** if the task involves creating or changing files → **agent mode**. Pure question/text-generation → **ask mode**. The user can force either ("single-shot" → ask; "agent" → agent).

## Agent mode (default for code tasks)

The delegate model runs as a coding agent (aider) in the current directory — it explores the repo, reads files, and applies edits itself.

**Task fit — check before delegating.** Agent mode excels at greenfield and well-bounded changes. Before delegating something described as "new", spend one cheap check (a `ls`/glob of the target path, not file reading): if substantial existing code is already there, the task is really a surgical edit — tell the user delegation fits it poorly and either do it yourself or narrow the delegate's scope to a bounded piece. A delegate can't know what it's overwriting.

1. Do NOT read source files, gather context, or restate the change in detail. Pass the user's task through nearly verbatim, adding only facts you already have (e.g. a file path or route name the user mentioned). If the task references chat context the delegate can't see, add one short sentence covering it.

   Hand the delegate its files upfront: files to EDIT as positional args, reference patterns via `--read`. Aider's one-shot mode only tolerates a few "add this file to the chat" rounds before quitting with no edits — a delegate that must discover its context mid-run will stall. Also keep it away from large generated/translation files (`.arb`, lockfiles): add those keys yourself in review with targeted edits.

   ```bash
   bash ~/.claude/skills/delegate/run.sh agent <key> "<task text>" [known-file-paths...]
   ```

   Passing known file paths helps the agent start in the right place but is optional.

2. Verify cheaply: `git diff --stat`, then the project's analyzer/linter or a quick targeted test if the project has one. Only read actual diffs if something looks wrong — then fix forward with targeted edits rather than redoing the work.

3. Report: what changed, which model did it, verification result.

## Ask mode (single-shot: prompt in, text out)

The remote model sees only your prompt — no files, no tools. Inline what it needs (file contents, constraints, expected output format), send, then review the reply critically before integrating it; external output can be wrong or subtly hallucinated.

```bash
bash ~/.claude/skills/delegate/run.sh <key> "$(cat <<'PROMPT'
...self-contained prompt...
PROMPT
)"
```

Vision: attach one image with `-i` (all configured models accept images) — e.g. `run.sh gemini -i /tmp/design.png "extract a full design spec"`.

## Pipelines (multi-model flows)

When the user chains models (e.g. "gemini extracts the design, minimax implements, you review"), pass intermediate results through files, never through your own context:

```bash
bash ~/.claude/skills/delegate/run.sh gemini -i /tmp/design.png "extract spec..." > /tmp/spec.md
bash ~/.claude/skills/delegate/run.sh agent minimax "implement per the spec" --read /tmp/spec.md lib/target_dir/
```

(Extra args after the agent task go straight to aider — `--read <file>` attaches reference material read-only.) Your role stays senior review at the end: analyzer + `git diff`, targeted fixes only.

## Errors

- `$VAR is not set`: Claude Code's shell is non-interactive, so exports in `~/.zshrc` are invisible — the user must put them in `~/.zshenv` (see README.md). Tell them; don't ask them to paste keys into chat.
- Unknown/retired model id: `bash ~/.claude/skills/delegate/run.sh models <key>` lists live ids; update `models.conf`.
- `aider not installed`: relay the install command from the error.
