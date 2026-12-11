# Local LLM on pachimari

Two interchangeable backends behind one Open WebUI, started only while nobody is using the desktop.

| name | stack | model | weights live in |
|---|---|---|---|
| `qwen` | Ollama | `qwen3:8b` (dense, 4-bit) | VRAM |
| `inkling` | llama.cpp `llama-server` | Inkling-2-Mini GSQ-RCO GGUF (26B MoE) | attention on the GPU, experts in system RAM |

```
browser -> chat.kornoglab.fr -> rproxy Traefik (192.168.0.21) -> http://192.168.0.33:3000 (Open WebUI)
                                                                   |-- ollama:11434   (qwen)
                                                                   '-- llama:8080     (inkling)
```

Pachimari has 6 GB of VRAM, so only one backend runs at a time. Ollama and llama-server are also published on
`127.0.0.1` only, for `llm-bench`. The service is best effort: pachimari is often off or busy, and Traefik answers
502/504 then (see `docs/potential-services.md`, row 13, for the "optional backend" idea).

It is deployed by the Ansible role `llm_stack`, as an **opt-in play** (like `ymir_stack`): a normal `site.yml` run
never touches the desktop. Pachimari is in the inventory group `gaming` with a local connection; its settings are in
`ansible/host_vars/pachimari.yml`.

## What the role does and does not do

Does: checks the NVIDIA driver, Docker and its `nvidia` runtime (stops with a clear message otherwise); installs the
NVIDIA container toolkit **on Debian-family hosts only**; adds you to the `docker` group when that group exists;
creates `/opt/llm` (compose file and a generated Open WebUI secret key, mode 0600, never in git) and `/srv/llm`
(models, Ollama store, Open WebUI data); installs `llm-switch`, `llm-bench` and `llm-idle-toggle`
in `/usr/local/bin` and a systemd timer (every 30 s); downloads the Inkling GGUF (about 11 GB, resumable); pulls
`qwen3:8b`. Nothing keeps running afterwards: the timer stops everything until you pick a backend.

Does not: install the NVIDIA driver, Docker, or anything on another distribution than Debian-family (see step 2).

## Before you start (not verified: pachimari's distribution)

The repo says the controller (pachimari) runs Bazzite (`uv tool install` comment in `ansible/README.md`), an immutable
Fedora-based distribution. The role was written and tested with Debian/Ubuntu in mind for the toolkit install, so on
Bazzite the prerequisites (driver, Docker, container toolkit) have to be in place by hand first, following Bazzite's
own documentation. I have not verified those steps. The role then only checks them:

```bash
nvidia-smi                                   # lists the RTX 2060
docker compose version                       # the compose plugin is there
docker info --format '{{json .Runtimes}}'    # contains "nvidia"
```

If Docker is not an option on that system, stop here: the role would need a Podman variant (not written).
SELinux: with SELinux enabled the role adds `:z` to the bind mounts by itself (`llm_stack_selinux_relabel`).

Also needed: about 25 GB free under `/srv` (models 11 GB + 5 GB, images, Open WebUI data), and a desktop session
that reports idle state to systemd-logind (GNOME and KDE do).

## 1. Get the change

```bash
cd kornogHosted && git pull
cd ansible && ansible-galaxy collection install -r requirements.yml    # already done on this controller
```

## 2. Prerequisites on pachimari

1. NVIDIA driver: `nvidia-smi` must list the GPU.
2. Docker Engine with the compose plugin: `docker compose version`.
3. NVIDIA container toolkit configured for Docker: on Debian/Ubuntu the role does it. Elsewhere:
   `sudo nvidia-ctk runtime configure --runtime=docker && sudo systemctl restart docker`, check that
   `docker info --format '{{json .Runtimes}}'` lists `nvidia`.

## 3. Install

Look first, then apply (as always, from `ansible/`). A first pass without the large downloads:

```bash
ansible-playbook site.yml --limit pachimari --tags llm -K --check --diff
ansible-playbook site.yml --limit pachimari --tags llm -K \
  -e llm_stack_download_inkling=false -e llm_stack_pull_qwen=false
```

`--limit pachimari` is needed: without it the `always`-tagged connection checks of the guest plays would run too.
`--check` stops early on the driver and Docker probes only if they fail, and most command tasks are skipped in a dry
run. Then the full run (about 16 GB of downloads: use `tmux`, it is resumable and safe to repeat):

```bash
ansible-playbook site.yml --limit pachimari --tags llm -K
```

Log out and in again so the `docker` group applies, then `llm-switch status`.

Useful variables (in `host_vars/pachimari.yml` or `-e`): `llm_stack_inkling_gguf`, `llm_stack_inkling_n_cpu_moe`,
`llm_stack_context`, the three image variables (pin them once it works), `llm_stack_webui_bind` (already set to the
LAN address). All of them, with comments: `ansible/roles/llm_stack/defaults/main.yml`.

## 4. Test Qwen (Ollama)

```bash
llm-switch qwen --now
docker exec ollama nvidia-smi                       # must list the GPU: proves the toolkit works
curl -s localhost:11434/api/generate -d '{"model":"qwen3:8b","prompt":"Say hi in French","stream":false}' | head -c 300
nvidia-smi --query-gpu=memory.used --format=csv     # model loaded after the call
```

## 5. First start of Open WebUI

Open `http://192.168.0.33:3000` and create the admin account (the first signup becomes admin). Then:

- Admin Settings, General: switch **Enable New Sign Ups** off.
- Admin Settings, Connections: Ollama `http://ollama:11434`, OpenAI `http://llama:8080/v1` with key `none`.
  The compose environment is only read on the first start; change these here afterwards.
- Chat with `qwen3:8b`.

## 6. Test Inkling (llama.cpp)

```bash
llm-switch inkling --now
docker logs -f llama            # wait for "server is listening"; loading about 11 GB takes a while
curl -s localhost:8080/v1/models | head -c 300
nvidia-smi --query-gpu=memory.used --format=csv
```

Reload the Open WebUI page: the Inkling model replaces `qwen3:8b` in the picker (that backend is stopped).

Tuning VRAM: while it generates, `nvidia-smi` should show roughly 5 to 5.5 GB used. If it is far below, lower the
number of layers whose experts stay in RAM, set it in `host_vars/pachimari.yml` (`llm_stack_inkling_n_cpu_moe: 18`),
re-apply `--tags llm_config`, then `llm-switch inkling --now` (the container is recreated with the new flags).
Out of memory: raise the number again. Too slow or RAM tight: use `Q2_K_XL` or `IQ2_S`
(`llm_stack_inkling_gguf`, then re-run the full play to download it).

## 7. Compare the two

```bash
llm-switch off && llm-bench --baseline              # desktop-only GPU/RAM usage
llm-switch qwen --now    && llm-bench qwen
llm-switch inkling --now && llm-bench inkling
```

Reports land in `./results/<backend>-<date>.md`: speed, peak VRAM/RAM, and every answer. Read them side by side.
Make the thinking comparable: Qwen3 thinks by default, Inkling runs at `--reasoning-effort medium` (try
`llm-bench inkling --effort low`). The automatic pass/fail checks are crude, read the answers. The RAM figure
under-counts memory-mapped weights: also watch `free -h` and `docker stats`.

## 8. Idle automation

```bash
llm-switch qwen            # without --now: runs only while your session is idle
systemctl list-timers llm-idle-toggle.timer
journalctl -u llm-idle-toggle -n 20
```

While you are at the desktop the containers are stopped within 30 s (this cuts any chat in progress). When the
session is idle (screen blanked or locked, depending on your desktop settings) they start again. Games normally
inhibit idle, so playing counts as "in use". `llm-switch off` disables everything until you pick a backend.

## 9. Cutover: the LAN service

The route is prepared but not live (`rproxy/traefik/pending/routes-pachimari.yml`, same convention as
`routes-z2m.yml`). Once Open WebUI answers on `http://192.168.0.33:3000`:

```bash
git mv rproxy/traefik/pending/routes-pachimari.yml rproxy/traefik/dynamic/
cd ansible && ansible-playbook site.yml --limit rproxy --tags stacks -K
```

Then add the UniFi Local DNS A record `chat.kornoglab.fr` -> `192.168.0.21`, and test:
`curl --resolve chat.kornoglab.fr:443:192.168.0.21 https://chat.kornoglab.fr/`. Add the record to the "Current
records" table of the README. Rollback: `git mv` the file back to `pending/`, re-apply, delete the DNS record.

Port 3000 is bound to the LAN address only. A `ufw` rule is not a reliable way to restrict it, because ports published
by Docker bypass ufw. Access control is Open WebUI's own accounts (sign-ups off); Authelia can become a Traefik
middleware once it exists.

## Troubleshooting

| symptom | cause / fix |
|---|---|
| Role stops: "nvidia-smi does not work" | driver not installed or loaded (Secure Boot, no reboot): step 2 |
| Role stops: "Docker has no `nvidia` runtime" | toolkit not configured for Docker: step 2.3 |
| `docker exec ollama nvidia-smi` fails | same cause, or Docker was not restarted after configuring the runtime |
| `llama` exits, log mentions architecture `inkling2_loop` | llama.cpp image older than build b12611: pin a newer `server-cuda` tag in `llm_stack_llama_image` |
| `llama` out of memory at start | `llm_stack_inkling_n_cpu_moe` too low for the VRAM left: raise it, or smaller quant, or lower `llm_stack_context` |
| Container cannot read `/models` or write its data | SELinux label: check `llm_stack_selinux_relabel` is true |
| Very slow Inkling | most experts in RAM: expected; tune `n_cpu_moe`, try a smaller quant, lower the reasoning effort |
| Open WebUI shows no model | backend stopped or page not reloaded; Admin Settings, Connections |
| Nothing starts after `llm-switch qwen` | you are not idle (by design): use `--now` or lock the screen; `journalctl -u llm-idle-toggle` |
| NVIDIA toolkit apt task fails (Debian/Ubuntu) | install it by hand from NVIDIA's guide, then re-run with `-e llm_stack_install_nvidia_toolkit=false` |

Roll back the install: `llm-switch off && sudo systemctl disable --now llm-idle-toggle.timer`. Data stays in `/srv/llm`.

## What was and was not tested

Tested in a sandbox without GPU, systemd or Docker (fake `nvidia-smi` and `docker`): playbook syntax and
`ansible-lint`, the play against this repo's inventory (local connection), the failure messages, the configuration tasks
(directories, secret generation, templates, compose file validity, rendered scripts), idempotency of a second run,
and `llm-bench` against a mock streaming server. **Not tested**: the NVIDIA toolkit repository tasks, the downloads,
the Ollama pull, the systemd timer, the SELinux labels, anything involving the real GPU or llama.cpp, and the idle
detection on your desktop. Expect to fix small things on first contact.
