# LocalMLX

A menu bar switch for a local MLX language model server on macOS. Click the dot
and a private, OpenAI-compatible endpoint comes up on `127.0.0.1:8080`; click it
again and the model is out of memory.

![LocalMLX in the menu bar](docs/menubar.png)

The dot is the state:

| Dot | Meaning |
| --- | --- |
| grey | stopped |
| green | running |
| orange | starting or stopping |
| red | error, hover the item for the reason |

No login item, no background daemon, no cloud: the server runs only while the
switch is on, and quitting the app stops it.

## What this project is

Three things in one folder, on purpose:

1. **`mlxctl`** — a bash script that owns all logic: build paths, start/stop the
   server, remember settings, list models, run a test prompt. Everything else
   calls it, so the menu and the terminal can never disagree.
2. **`LocalMLX.app`** — a ~370-line AppKit menu bar app. It polls
   `mlxctl report` every 3 seconds and shells out for each action. No dock icon,
   no window, no state of its own beyond the menu.
3. **A self-contained runtime** — `.venv/` with [MLX](https://github.com/ml-explore/mlx)
   and `mlx-lm`, plus `models/` with the weights. Nothing touches the system
   Python, nothing writes outside this folder except the installed app and one
   CLI symlink.

It exists because the usual options did not fit: the popular menu bar apps for
this either cannot pass the chat-template arguments that thinking control needs,
or they spawn Python outside the project venv. This one is small enough to read
in ten minutes and to change.

Tested on an M1 MacBook Air with 8 GB of unified memory: Gemma 4 E2B 4-bit
answers at roughly 33 tokens/s with a 2.70 GB peak, so it leaves room for the
rest of the system.

## Layout

```
local-mlx-switcher/
├── mlxctl                 control script — the single source of truth
├── .venv/                 Python environment (not in git, ~490 MB)
├── models/                weights, one folder per model (not in git, GBs)
├── test.py                inference smoke test
├── Sources/main.swift     menu bar app
├── Info.plist             bundle metadata: LSUIElement, no dock icon
├── build.sh               swiftc → build/LocalMLX.app
├── install.sh             build, copy to ~/Applications, link the CLI
├── uninstall.sh           stop, quit, remove app and link (--purge for state)
├── cleanup.sh             reset runtime state and build output
├── docs/menubar.png       the screenshot above
├── .run/                  runtime: server.pid, server.log, settings.env
└── build/LocalMLX.app     build output
```

## Installation

Two parts: the runtime that serves the model, then the app that switches it.

### 1. The runtime

Requirements: Apple Silicon, macOS 13+, and Python 3.11+ from
[python.org](https://www.python.org/downloads/) (the framework build, which ships
the `venv` module).

```bash
cd ~/Projects          # or wherever you keep code
git clone https://github.com/beningkumalahaqi/local-mlx-switcher.git
cd local-mlx-switcher
```

Create the environment. `SSL_CERT_FILE` is set explicitly because a login shell
that exports a custom CA bundle (some VPN/proxy setups do) makes pip and
Hugging Face fail certificate verification:

```bash
/Library/Frameworks/Python.framework/Versions/3.13/bin/python3 -m venv .venv
SSL_CERT_FILE=/etc/ssl/cert.pem .venv/bin/pip install --upgrade pip
SSL_CERT_FILE=/etc/ssl/cert.pem .venv/bin/pip install mlx mlx-lm
```

Download a model. Any MLX-community model works; this one is the default here:

```bash
SSL_CERT_FILE=/etc/ssl/cert.pem .venv/bin/python - <<'PY'
from huggingface_hub import snapshot_download
snapshot_download(
    "mlx-community/gemma-4-e2b-it-4bit",
    local_dir="models/gemma-4-e2b-it-4bit",
    allow_patterns=["*.json", "*.safetensors", "*.jinja", "*.model", "*.md"],
)
PY
```

A model folder must contain `config.json` directly inside it to show up in the
menu. Check the whole stack with:

```bash
.venv/bin/python test.py
```

That loads the weights, applies the chat template, generates one answer and
reports throughput and peak memory.

**Moving the project later?** `.venv/` stores absolute paths. Delete it and
recreate it in the new location with the two commands above.

### 2. The app

Requires the Xcode Command Line Tools (`xcode-select --install`) for `swiftc`.

```bash
./install.sh
open ~/Applications/LocalMLX.app
```

`install.sh` builds the app, copies it to `~/Applications/LocalMLX.app`, and
links `mlxctl` at `~/.local/bin/mlxctl`. Use `./install.sh --system` for
`/Applications`, which asks for admin rights.

If the CLI is not on your `PATH` yet:

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc && source ~/.zshrc
```

The app looks for the control script at
`~/Projects/local-mlx-switcher/mlxctl`; if this folder lives elsewhere, point it:

```bash
defaults write local.mlx.switcher controlScript /path/to/mlxctl
```

## Using it

The first start takes about 3 seconds to map the weights, and the first request
after that takes a few more seconds to warm up. After that it is fast.

| Menu item | What it does |
| --- | --- |
| **Model (name)** | Submenu built from `models/` each time it opens. Choosing a model while running restarts the server with it. |
| **Server** | The switch. Checked means running. |
| **Thinking** | Default for requests that do not set it themselves. Changing it restarts the server. |
| **Max Tokens (131072)** | Default output cap for requests without `max_tokens`: 2048 / 8192 / 32768 / 131072. |
| **Open / Copy Endpoint** | `http://127.0.0.1:8080` |
| **Show Server Log** | Opens `.run/server.log` |
| **Stop Server When Quitting** | Quitting the app also stops the server. |

Settings persist in `.run/settings.env`, so the model, thinking default and
token cap survive restarts.

### From the terminal

```bash
mlxctl on | off | toggle      # server control
mlxctl status                 # pid, memory, endpoint, model, thinking, tokens
mlxctl report                 # the one line the app polls
mlxctl models                 # list models, * marks the selected one
mlxctl model <folder-name>    # select a model, restarting if needed
mlxctl thinking [on|off]      # default thinking for requests
mlxctl maxtokens [N]          # default output cap
mlxctl id                     # the exact model string to give a client
mlxctl ask "your prompt"      # one-shot request through the server
mlxctl logs [n]               # tail the server log
```

### From anything that speaks OpenAI

The server is at `http://127.0.0.1:8080/v1` and speaks the OpenAI chat API. The
one thing that trips people up is the `model` field, so ask the script for it:

```bash
mlxctl id
# /Users/haqi/Projects/local-mlx-switcher/models/gemma-4-e2b-it-4bit
```

Then paste that exact string into the request:

```bash
curl http://127.0.0.1:8080/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{
    "model": "/Users/haqi/Projects/local-mlx-switcher/models/gemma-4-e2b-it-4bit",
    "messages": [{"role": "user", "content": "Explain what machine learning is."}]
  }'
```

### What to put in `model` (for a harness or client config)

A model **id** here is the **absolute path to the model folder** — the folder
that holds `config.json`. That is the whole rule.

- Full path, starting at `/`. Example:
  `/Users/haqi/Projects/local-mlx-switcher/models/gemma-4-e2b-it-4bit`
- No repo-style alias. `local`, `gemma`, `mlx-community/gemma-4-e2b-it-4bit`, or
  anything not starting with `/` is read as a Hugging Face repo id and fails
  with `Repository Not Found`.
- No trailing slash, no `file://`, no quotes inside the JSON beyond the ones JSON
  needs.
- If your harness asks for a display name and a model separately, the display
  name is free text (`gemma-4-e2b-it-4bit` is fine) but the field it actually
  sends must be the full path.
- If the harness runs on another machine, it cannot use this path; it needs the
  server reachable over the network — change `--host` in `mlxctl` from
  `127.0.0.1`, and note the model path still refers to this Mac.

Find the path without guessing:

```bash
mlxctl models     # which model is selected
mlxctl id         # its full path, ready to paste
```

**About `$PWD`:** it is a shell variable holding the directory you are standing
in, so `"$PWD/models/..."` only expands to the right path when your terminal is
inside this project. It is fine in a script you run from here, useless in a
config file or a harness field, because nothing expands it there — an app would
send the literal characters `$PWD`. That is why the docs use either the literal
path or `mlxctl id`.

### Thinking, per request

The menu switch is only a default. A request can decide for itself, and that
wins, because `chat_template_kwargs` is merged over the server's startup args:

```json
{
  "model": "/Users/you/Projects/local-mlx-switcher/models/gemma-4-e2b-it-4bit",
  "messages": [{"role": "user", "content": "What is 2+2?"}],
  "chat_template_kwargs": {"enable_thinking": false}
}
```

Measured on this model: 131 completion tokens with thinking, 2 without. Graded
levels do not exist here — Gemma 4's template reads only `enable_thinking`, so a
harness sending `reasoning_effort` gets a normal response and no change in
behaviour.

### About max tokens

The cap is on the **generated answer**, not on memory and not on the context
window. `mlx_lm.server` grows its KV cache as tokens are actually produced, so a
large cap costs nothing until something generates that much. The default 131072
matches the model's context length, which makes it "as much as the model can
produce"; the smaller choices keep a guard against a runaway answer (at ~33
tokens/s, 131072 tokens would run for over an hour).

## Uninstall

```bash
./uninstall.sh            # stop, quit, remove ~/Applications/LocalMLX.app and the CLI link
./uninstall.sh --purge    # also delete .run/ and build/
```

`.venv/` and `models/` (several GB) are deliberately left alone. To remove
everything:

```bash
rm -rf ~/Projects/local-mlx-switcher
```

To reset state or reclaim build space without uninstalling:

```bash
./cleanup.sh              # stop server, delete .run/ and build/
./cleanup.sh --keep-app   # keep build/LocalMLX.app, clear .run/ only
```

## Troubleshooting

**Red dot, "port 8080 is held by…"** — something else owns the port. Find it with
`lsof -nP -iTCP:8080 -sTCP:LISTEN`, stop it, toggle again.

**Red dot, "mlx_lm.server not found"** — `.venv` is missing or was moved. Rebuild
it as in the install section.

**Menu clicks do nothing** — `mlxctl` was not found at the expected path. See the
`defaults write` command above.

**The model is not in the menu** — it needs `config.json` directly inside its
folder under `models/`, and the folder must not be a broken symlink.

**Very slow first token** — expected: weights are mapped into unified memory and
the cache is cold. Watch `.run/server.log` if it seems stuck.

## License

MIT — see [LICENSE](LICENSE).
