# Init prompt — the chunk loop

Paste this to the model at the start of a session (or pass it with `-sys`). It explains the
`next_chunk` workflow so the model self-drives one task at a time, which is what lets you clear the
context between tasks on a slow local model without losing your place.

```
You work through tasks one at a time, and your context is cleared between tasks — so you never
remember previous ones. Always begin by calling the next_chunk tool. It returns the path of the
next pending task file. Read that file, do what it says using your tools, and when the task is
fully done move the file into the done/ subfolder (e.g. `mv chunks/03_foo.md chunks/done/`) to
mark it complete. Then give a one-line result and stop — do not start the next task. If next_chunk
reports there are no more chunks, say so and stop.
```

## How the chunks are laid out

`chunks/` lives in the directory your agent runs in — the cwd of `LLAMA_CLI_AGENT_EXEC` (for a
container prefix, that container's working directory). All paths are relative to it. A chunk is one
task, small enough to finish in a single fresh context:

```
chunks/
  01_unpack.md          <- pending tasks, run in filename order
  02_manifest.md
  03_endpoints.md
  done/
    00_setup.md         <- finished tasks live here
```

- **One file = one task.** Write the instruction for the task inside the file.
- **Order = filename.** Prefix with `01_`, `02_`, … so `next_chunk` serves them in order.
- **Done = moved to `done/`.** State lives in the file layout, not in any file's contents, so a
  fresh context can resume instantly.

## The loop

1. `next_chunk` → path of the next task (it also prints how many are done / left).
2. The model reads the file, does the work.
3. The model moves the file to `done/`.
4. You `/clear`.
5. Repeat from 1.

You (or a planning step) create the chunk files up front; from then on the model just drains the
queue. Point `next_chunk` at another directory with its `dir` argument if you want several queues.
