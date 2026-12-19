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
- Every `bash` command's output is teed to `/tmp/llama-cli-agent/out-N.txt` inside the sandbox, and the reply
  leads with `exit C | N rader, M byte -> <file>` so a context-aware model sees the size first. Output within
  `LLAMA_CLI_AGENT_MAX_OUTPUT` bytes is shown in full; larger output shows the first 40 / last 20 lines and the
  model pages the rest with `read_file <file> <start> <end>`. The model's command is passed on stdin, so it is
  never shell-quoted.
- Step limit, no dangling `tool_calls` in the history.
- **Ctrl+C never quits.** On a slow local model the first press isn't instant, so a reflexive second
  press must not kill the run: Ctrl+C only aborts the current reply or tool and returns you to the
  prompt (at the prompt it clears the current line). Quit with `/exit` or Ctrl+D; Ctrl+\ (SIGQUIT)
  force-kills if something is truly wedged.

## The chunk queue (`chunk` / `next_chunk`)

A slow local model fills its context fast, so you clear it between tasks. The queue lets the model
pick up where it left off without you re-explaining anything: tasks are `*.md` files in `chunks/`
(relative to the agent's working directory), served in numeric order (`01_`, `02_`, … `100_`);
finished ones move to `chunks/done/`. State lives in the file layout, not in any file's contents,
so a fresh context resumes instantly. The loop is: get the next task → do it → mark it done →
`/clear` → repeat.

Two front-ends, one convention:

- **`chunk`** (the script in this repo — put it on the sandbox's PATH) gives the model and you a
  small verb set:

  | | |
  |---|---|
  | `chunk add <slug> [text]` | create `chunks/NN_<slug>.md`, NN auto-numbered (body = text, stdin, or empty) |
  | `chunk list` | the whole queue in order + a done/left count |
  | `chunk next` | the next task's path **and its contents** |
  | `chunk read <name>` | one task, with line numbers |
  | `chunk done [name]` | move a task to `done/` (no name = the next one) |

  Numbering is `max+1` across both pending and `done/`, so numbers are never reused and order is
  stable. Name matching is by basename only (literal substring), so a task name can't reach a file
  outside the queue. It only moves and numbers files — it never reads or judges a task's contents.

  `chunk next` keeps `chunks/next_chunk.md` pointing at the current task (a symlink, so it is never
  served as a task itself), giving a stable path to read without knowing the number or listing the
  directory. With an empty queue it distinguishes two cases: all tasks done (exit 0), versus nothing
  planned yet — which **fails** (exit 3) telling you to plan the work with `chunk add` first, rather
  than leaving a weak model to guess.

- **`next_chunk`** (a built-in tool, so it works with no extra install) follows the *exact same*
  convention and, if `chunk` is on PATH, simply defers to `chunk next` — one behaviour either way.
  It returns the next pending task's path plus a done/left count. Point it at another directory with
  the `dir` argument for parallel queues.

See [INIT-PROMPT.md](INIT-PROMPT.md) for ready-to-paste prompts — one that makes the model turn a
brief into the queue (`chunk add`), and one that makes it self-drive the loop — and for the layout
of a `chunks/` directory.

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
| `LLAMA_CLI_AGENT_PERSIST` | on | `0` = one-shot shell per `bash` call instead of the persistent session |

Commands: `/agent` (status), `/agent on|off`, `/agent yes|ask`, `/agent exec CMD`.

### The persistent shell

`bash` calls run in one long-lived shell inside the sandbox, so `cd` and environment variables
survive from one call to the next, and a relative path in a later `read_file`/`write_file`/`edit_file`
resolves against wherever the model last `cd`'d. Each command is delivered to that shell by a
random-nonce here-document and run with `. cmd </dev/null`, so the command needs no shell-quoting
and a command that reads stdin (a bare `cat`, a REPL) gets EOF instead of eating the control
channel. If the shell ever dies (e.g. the model runs `exit`), it is restarted on the next call and
`cd`/env reset. Set `LLAMA_CLI_AGENT_PERSIST=0` to go back to a fresh shell per call.

## Caveats

- The model decides what to run. Without a sandbox it acts with your user's rights; keep confirmation on.
- A hung `bash` command blocks until it finishes or you press Ctrl+C (which drops the shell and restarts it).
- Reasoning models: cap thinking (`--reasoning-budget N`), or a single step can take minutes on slow hardware.

## License

MIT, like llama.cpp.
