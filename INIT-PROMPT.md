# Init prompts — planning then the chunk loop

A slow local model fills its context fast, so you work one task at a time and clear the context
between tasks. The `chunk` CLI (installed alongside this patch) holds the queue so the model never
has to remember previous tasks: it just asks for the next one.

There are two phases, each with a prompt you can paste (or pass with `-sys`):

1. **Structure** — the model turns a brief or a `TODO.md` into a queue of small task files.
2. **Loop** — the model drains the queue, one task per fresh context.

## `chunk` in one screen

```
chunk add <slug> [text...]   create chunks/NN_<slug>.md (NN auto-numbered). Body = the text,
                             or piped stdin, or empty. Prints the path.
chunk list                   the whole queue in order, plus a done / left count
chunk next                   the next pending task's path AND its full contents
chunk read <name>            print one task (pending or done) with line numbers
chunk done [name]            move a task to done/ (no name = the next one in the queue)
```

Tasks are `*.md` files in `chunks/` (relative to the agent's working directory), served in
numeric order (`01_`, `02_`, … `100_`). Finished ones move to `chunks/done/`. State lives in the
file layout, not in any file's contents, so a fresh context resumes instantly. `chunk` only ever
*moves and numbers* files — it never reads or judges what a task says.

`chunk next` also refreshes `chunks/next_chunk.md` — a symlink that always points at the current
task — so you can read the task from that one stable path without knowing its number, and never
need to `ls` the directory. (It is a symlink, so it is never served as a task itself.)

## Phase 1 — structure prompt

```
You are planning, not executing. Read the brief (or TODO.md) I point you at. First think
through the work and write a short ordered plan. Then turn each step into one task by calling
`chunk add <slug>` once per step, in order, piping the task's instructions in on stdin, e.g.:

  printf 'Unpack app.apk into ./unpacked/ with apktool and list the output.' | chunk add unpack

Keep each task small enough to finish in a single fresh context. Do NOT do the work now and do
NOT put findings or conclusions in the tasks — only instructions. When done, run `chunk list`
and show it to me. Then stop.
```

## Phase 2 — loop prompt

```
You work through tasks one at a time, and your context is cleared between tasks — so you never
remember previous ones. Always begin by running `chunk next` (via the bash tool) — do not look
around with ls or find first; `chunk next` tells you everything. It prints the next task's path
and contents (also at the stable path chunks/next_chunk.md). Do what it says using your tools.
When the task is fully done, run `chunk done <name>` with the filename it showed you (e.g.
`chunk done 03_decompile.md`). Then give a one-line result and stop — do not start the next task.
If `chunk next` reports all chunks are done, say so and stop. If instead it says there is no queue
yet, stop and plan the work first: create the tasks with `chunk add`, then run `chunk next` again.
```

Between tasks you `/clear`, then send a one-word nudge ("continue") — the model runs `chunk next`
and picks up the next task with a clean context.

## The layout

```
chunks/
  01_unpack.md          <- pending tasks, served in numeric order
  02_manifest.md
  03_endpoints.md
  done/
    00_setup.md         <- finished tasks live here
```

- **One file = one task.** The instruction for the task is the file's contents.
- **Order = the NN_ number.** `chunk add` assigns the next free number (across pending *and* done,
  so numbers are never reused and the order is stable).
- **Done = moved to `done/`.** `chunk done` does the move; nothing in a file's text marks state.

## Without the `chunk` CLI

The patch also ships a built-in `next_chunk` tool that follows the exact same convention (same
`*.md` files, same numeric order, same `done/`). If `chunk` is on PATH the tool defers to it, so
there is one behaviour either way; if it isn't, `next_chunk` still works on its own. `chunk` adds
the `add`/`list`/`read`/`done` verbs that make the queue pleasant to build and drive by hand.
