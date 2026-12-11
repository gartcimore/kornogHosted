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

## The machine (checked 2026-12-11)

Bazzite 45 (Kinoite, KDE), image `bazzite-nvidia:stable`, NVIDIA driver 580.196.11 (supports the RTX 2060),
SELinux **enforcing**, Podman present, **no Docker**. Bazzite is built around Podman, so the role uses it:

- containers run as **rootful Podman**, described as **Quadlet** units in `/etc/containers/systemd/`
  (`llm.network`, `ollama.container`, `llama.container`, `open-webui.container`), so they are plain systemd
  units (`ollama.service`, `llama.service`, `open-webui.service`);
- the GPU is passed with **CDI** (`AddDevice=nvidia.com/gpu=all`), from a spec produced by `nvidia-ctk`;
- SELinux stays enforcing: bind mounts get `:z`, and the two GPU containers run with
  `SecurityLabelDisable=true` (the usual way to let a container open `/dev/nvidia*`; variable
  `llm_stack_gpu_label_disable`);
- nothing is layered with `rpm-ostree` and nothing is installed on the host system.

## What the role does and does not do

Does: checks the driver, Podman with Quadlet and `nvidia-ctk`; generates `/etc/cdi/nvidia.yaml` if no
`nvidia.com/gpu=all` device exists (and then adds a boot-time unit that regenerates it, because a driver update
makes the spec stale); creates `/opt/llm` (generated Open WebUI secret, mode 0600, never in git) and `/srv/llm`
(models, Ollama store, Open WebUI data); writes the Quadlet units; installs `llm-switch`, `llm-bench`,
`llm-idle-toggle`, a systemd timer (every 30 s) and a sudoers rule that lets your user run that one script
without a password; pre-pulls the three images; downloads the Inkling GGUF (about 11 GB, resumable); pulls
`qwen3:8b`. Nothing runs afterwards: the timer keeps everything stopped until you pick a backend.

Does not: install the driver, Podman or the NVIDIA container toolkit. If `nvidia-ctk` is missing the role stops
with a message (on an rpm-ostree system it would have to be layered and the machine rebooted: not automated).

## 1. Get the change and check the prerequisites

```bash
cd ~/depots/kornogHosted && git pull
nvidia-smi | head -4
podman --version
nvidia-ctk --version && nvidia-ctk cdi list      # the list may be empty: the role generates the spec
getenforce                                       # Enforcing
```

If `nvidia-ctk` is not found, stop and tell me: that is the one prerequisite that may need layering.

Needs about 25 GB free under `/srv` and `/var` (models 16 GB, three images, Open WebUI data).

## 2. Install

From `ansible/` on pachimari. Look first, then a first pass without the large downloads:

```bash
cd ansible
ansible-playbook site.yml --limit pachimari --tags llm -K --check --diff
ansible-playbook site.yml --limit pachimari --tags llm -K \
  -e llm_stack_pull_images=false -e llm_stack_download_inkling=false -e llm_stack_pull_qwen=false
```

`--limit pachimari` is required: without it the `always`-tagged connection checks of the guest plays run too.
Then the full run (several GB of images plus 16 GB of models: use `tmux`; it resumes and is safe to repeat):

```bash
ansible-playbook site.yml --limit pachimari --tags llm -K
```

Useful variables (in `host_vars/pachimari.yml` or `-e`): `llm_stack_inkling_gguf`, `llm_stack_inkling_n_cpu_moe`,
`llm_stack_context`, the three image variables (pin them once it works), `llm_stack_webui_bind` (already the LAN
address). All of them, commented: `ansible/roles/llm_stack/defaults/main.yml`.

Check afterwards: `llm-switch status` (all three `inactive`), `ls /etc/containers/systemd`,
`systemctl cat ollama.service | head -20` (the unit generated from the Quadlet file).

## 3. Test Qwen (Ollama)

```bash
llm-switch qwen --now
sudo podman exec ollama nvidia-smi                  # must list the GPU: proves CDI works
curl -s localhost:11434/api/generate -d '{"model":"qwen3:8b","prompt":"Say hi in French","stream":false}' | head -c 300
nvidia-smi --query-gpu=memory.used --format=csv     # model loaded after the call
journalctl -u ollama -n 30 --no-pager               # when something fails
```

## 4. First start of Open WebUI

Open `http://192.168.0.33:3000` and create the admin account (the first signup becomes admin). Then:

- Admin Settings, General: switch **Enable New Sign Ups** off.
- Admin Settings, Connections: Ollama `http://ollama:11434`, OpenAI `http://llama:8080/v1` with key `none`.
  The container environment is only read on the first start; change these here afterwards.
- Chat with `qwen3:8b`.

## 5. Test Inkling (llama.cpp)

```bash
llm-switch inkling --now
journalctl -u llama -f                  # wait for "server is listening"; loading about 11 GB takes a while
curl -s localhost:8080/v1/models | head -c 300
nvidia-smi --query-gpu=memory.used --format=csv
```

Reload the Open WebUI page: the Inkling model replaces `qwen3:8b` in the picker (that backend is stopped).

Tuning VRAM: while it generates, `nvidia-smi` should show roughly 5 to 5.5 GB used. If it is far below, lower the
number of layers whose experts stay in RAM: set `llm_stack_inkling_n_cpu_moe: 18` in `host_vars/pachimari.yml`,
re-apply with `--tags llm_config` (a running unit is restarted with the new flags). Out of memory: raise the
number again. Too slow or RAM tight: use `Q2_K_XL` or `IQ2_S` (`llm_stack_inkling_gguf`, then re-run the full play
to download it).

## 6. Compare the two

```bash
llm-switch off && llm-bench --baseline              # desktop-only GPU/RAM usage
llm-switch qwen --now    && llm-bench qwen
llm-switch inkling --now && llm-bench inkling
```

Reports land in `./results/<backend>-<date>.md`: speed, peak VRAM/RAM, and every answer. Read them side by side.
Make the thinking comparable: Qwen3 thinks by default, Inkling runs at `--reasoning-effort medium` (try
`llm-bench inkling --effort low`). The automatic pass/fail checks are crude, read the answers. The RAM figure
under-counts memory-mapped weights: also watch `free -h` and `sudo podman stats`.

## 7. Idle automation (check this one on your desktop)

```bash
llm-switch qwen            # without --now: runs only while the desktop is idle or locked
systemctl list-timers llm-idle-toggle.timer
journalctl -u llm-idle-toggle -n 20
```

The script treats the desktop as free when every graphical session of your user has `IdleHint=yes` (GNOME sets it)
**or** `LockedHint=yes` (KDE sets it when the screen locks, as far as I know). On KDE that means: set
System Settings, Screen Locking, "Lock screen automatically after N minutes", and the LLM starts when the screen
locks. Games normally inhibit idle and locking, so playing counts as "in use". While you are at the desktop the
units are stopped within 30 s (this cuts any chat in progress). `llm-switch off` disables everything.

**Not verified on your Plasma version.** Test it once from an SSH session or a second console:

```bash
loginctl show-session "$(loginctl list-sessions --no-legend | awk '$3=="gart" {print $1}' | head -1)" -p Type -p IdleHint -p LockedHint
```

Run it while you use the desktop (expect `no`/`no`), then lock the screen (Meta+L) and run it again (expect
`LockedHint=yes`). If both stay `no` while locked, tell me the output: the detection then needs another signal.

## 8. After a driver update

A Bazzite update that changes the NVIDIA driver leaves `/etc/cdi/nvidia.yaml` describing the old libraries. The
role installed `llm-cdi-refresh.service` (only when it generated the spec itself) which regenerates it at every
boot. If containers fail to start after an update: `sudo nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml`.

## 9. Cutover: the LAN service

The route is prepared but not live (`rproxy/traefik/pending/routes-pachimari.yml`, same convention as
`routes-z2m.yml`). Once Open WebUI answers on `http://192.168.0.33:3000` **from another machine of the LAN**
(`curl -sI http://192.168.0.33:3000` from rproxy or your laptop: if it hangs, the Bazzite firewall is in the way,
check `sudo firewall-cmd --list-all`):

```bash
git mv rproxy/traefik/pending/routes-pachimari.yml rproxy/traefik/dynamic/
cd ansible && ansible-playbook site.yml --limit rproxy --tags stacks -K
```

Then add the UniFi Local DNS A record `chat.kornoglab.fr` -> `192.168.0.21`, and test:
`curl --resolve chat.kornoglab.fr:443:192.168.0.21 https://chat.kornoglab.fr/`. Add the record to the "Current
records" table of the README. Rollback: `git mv` the file back to `pending/`, re-apply, delete the DNS record.

Port 3000 is published on the LAN address only. Access control is Open WebUI's own accounts (sign-ups off);
Authelia can become a Traefik middleware once it exists.

## Troubleshooting

| symptom | cause / fix |
|---|---|
| Ansible: "Aborting, target uses selinux but python bindings (libselinux-python) aren't installed" | the modules ran with a Python without SELinux bindings: make sure `ansible_python_interpreter` is not forced for `pachimari` (inventory) and that `/usr/bin/python3` has `import selinux` |
| Role stops: "nvidia-smi does not work" | driver not loaded: reboot, check the Bazzite image is the `-nvidia` one |
| Role stops: "nvidia-ctk ... not found" | NVIDIA container toolkit not in the image: layer it, reboot, re-run |
| Role stops: "does not list nvidia.com/gpu=all" | CDI spec generation failed: run `sudo nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml` and read the error |
| `sudo podman exec ollama nvidia-smi` fails | CDI spec stale or SELinux denial: `journalctl -u ollama`, `sudo ausearch -m avc -ts recent`, section 8 |
| `llama` exits, log mentions architecture `inkling2_loop` | llama.cpp image older than build b12611: pin a newer `server-cuda` tag in `llm_stack_llama_image` |
| `llama` out of memory at start | `llm_stack_inkling_n_cpu_moe` too low for the VRAM left: raise it, or smaller quant, or lower `llm_stack_context` |
| Open WebUI cannot reach a backend | the `llm` network: `sudo podman network ls`; backend stopped; Admin Settings, Connections |
| Very slow Inkling | most experts in RAM: expected; tune `n_cpu_moe`, try a smaller quant, lower the reasoning effort |
| Nothing starts after `llm-switch qwen` | you are not idle/locked (by design): use `--now` or lock the screen; section 7 |
| `llm-switch` asks for a password | the sudoers rule is missing: re-run with `--tags llm_config` (`llm_stack_sudoers: true`) |

Roll back: `llm-switch off && sudo systemctl disable --now llm-idle-toggle.timer`, then remove the four files
`llm.network`, `ollama.container`, `llama.container`, `open-webui.container` from `/etc/containers/systemd/` and run
`sudo systemctl daemon-reload`. Data stays in `/srv/llm`; images: `sudo podman image prune -a`.

## What was and was not tested

Tested in a sandbox (Ubuntu, no GPU, no systemd) with fake `nvidia-smi`, `nvidia-ctk` and `systemctl` and the
real **Podman 4.9 Quadlet generator**: playbook syntax and `ansible-lint` (production profile), the play through
this repo's inventory, the failure messages, CDI spec generation, the Quadlet units (the generator accepts them and
produces the expected `podman run` lines), the sudoers rule with `visudo`, the idle script against fake sessions
(active, locked, idle, tty only, forced, off), the resumable GGUF download, idempotency of a second run and check
mode, and `llm-bench` against a mock server. **Not tested**: your Podman 5 and KDE, the real GPU and CDI, SELinux
behaviour, image pulls, the Ollama pull, the real systemd timer, idle/lock detection on Plasma, and llama.cpp on
the Inkling file. Expect to fix small things on first contact.
