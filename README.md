# llama-cli-agent

A small patch for [llama.cpp](https://github.com/ggml-org/llama.cpp) that turns `llama-cli` into a tool-using agent:
the model can run shell commands and read, write and edit files, and you approve every call (or let it run
inside a sandbox).

It was written for slow, local, large models (a 1-bit GLM-5.3-Flash on one RTX 5090 runs at ~2 tok/s), where
off-the-shelf agent harnesses are unusable: their 6–20k-token system prompts are re-read on every step. Here the
system prompt is ~100 tokens, the conversation is append-only (so llama-server's prompt cache only has to process
the new tool output each step), and long outputs are truncated with the full text saved to a file the model can
page through.

## What it adds

- `/agent on|off` — send five tools to the model: `bash`, `read_file` (line ranges), `write_file`, `edit_file`
  (replace one exact snippet), and `next_chunk` (the task queue, below).
- Tool calls are parsed by llama-server (`--jinja` chat templates), so it works with any model whose template
  supports tools (tested: Qwen4-35B-A3B, GLM-5.3-Flash).
- Every call is shown and asks `run? [y/N/a=always]`. `a`/`/agent yes` auto-runs, but only when a sandbox
  prefix is configured.
- All tools — including the file tools — run through one command prefix, so nothing touches the host unless you
  want it to.
- Output capped at 4 MiB while reading, truncated to `LLAMA_CLI_AGENT_MAX_OUTPUT` bytes (head + tail, UTF-8 safe)
  in the conversation; the full text goes to `/tmp/llama-cli-agent/out-N.txt` inside the sandbox.
- Step limit, no dangling `tool_calls` in the history.
- **Ctrl+C never quits.** On a slow local model the first press isn't instant, so a reflexive second
  press must not kill the run: Ctrl+C only aborts the current reply or tool and returns you to the
  prompt (at the prompt it clears the current line). Quit with `/exit` or Ctrl+D; Ctrl+\ (SIGQUIT)
  force-kills if something is truly wedged.

## The chunk queue (`next_chunk`)

A slow local model fills its context fast, so you clear it between tasks. `next_chunk` lets the model
pick up where it left off without you re-explaining anything: tasks are files in `chunks/` (relative to
the agent's working directory), ordered by filename; finished ones are moved to `chunks/done/`. Calling
`next_chunk` returns the next pending task's path plus a done/left count, so the loop is: `next_chunk` →
read it → do it → `mv` it to `done/` → `/clear` → repeat. State lives in the file layout, not in any
file's contents, so a fresh context resumes instantly. Point it at another directory with the `dir`
argument for parallel queues.

See [INIT-PROMPT.md](INIT-PROMPT.md) for a ready-to-paste prompt that makes the model self-drive this
loop, and for the layout of a `chunks/` directory.

## Build

```sh
git clone https://github.com/ggml-org/llama.cpp && cd llama.cpp
git checkout 279ba5e94eafd82b0ef120dcfae8ba09af4ddc12   # base commit (2026-12-09), see BASE_COMMIT
git apply /path/to/llama-cli-agent.patch
cmake -B build -DGGML_CUDA=ON && cmake --build build -j --target llama-cli
```

Newer llama.cpp commits usually apply with at most small fuzz; the patch only touches
`tools/cli/cli-context.{cpp,h}`.

## Use

```sh
# run the tools inside a container (recommended)
export LLAMA_CLI_AGENT_EXEC="docker exec -i -w /work mybox sh -c"
#   or: "lxc exec mybox --user 1000 --cwd /work -- bash -c"
export LLAMA_CLI_AGENT=1            # start with agent mode on (or type /agent on)
llama-cli -m model.gguf --jinja -c 32768
```

| Variable | Default | Meaning |
|---|---|---|
| `LLAMA_CLI_AGENT` | off | `1` = agent mode on at start |
| `LLAMA_CLI_AGENT_EXEC` | `sh -c` (**host**, always asks) | command prefix; the tool script is appended as one quoted argument |
| `LLAMA_CLI_AGENT_YES` | off | `1` = run without asking (only with a sandbox prefix) |
| `LLAMA_CLI_AGENT_HOST_OK` | off | `1` = allow auto-run on the host (you were warned) |
| `LLAMA_CLI_AGENT_MAX_STEPS` | 30 | tool rounds per user message |
| `LLAMA_CLI_AGENT_MAX_OUTPUT` | 6000 | bytes of tool output kept in the conversation |

Commands: `/agent` (status), `/agent on|off`, `/agent yes|ask`, `/agent exec CMD`.

## Caveats

- The model decides what to run. Without a sandbox it acts with your user's rights; keep confirmation on.
- Each `bash` call is a fresh shell (no persistent `cd`/variables).
- Reasoning models: cap thinking (`--reasoning-budget N`), or a single step can take minutes on slow hardware.

## License

MIT, like llama.cpp.
