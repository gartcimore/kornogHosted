# Local LLM on pachimari

A local chat (Open WebUI) on the desktop, started and stopped by you with `llm-switch` or two KDE launchers. Nothing runs at boot and nothing watches the desktop.

| name | stack | model | weights live in | status |
|---|---|---|---|---|
| `qwen` | Ollama | `qwen3:8b` (dense, 4-bit) | VRAM | **default** |
| `inkling` | llama.cpp `llama-server` | Inkling-2-Mini GSQ-RCO GGUF (26B MoE) | attention on the GPU, experts in system RAM | opt-in, see the RAM warning in section 5 |

```
browser -> ai.kornoglab.fr (lan-vpn) -> rproxy Traefik (192.168.0.21) -> http://192.168.0.33:3000 (Open WebUI)
                                                                   |-- ollama:11434   (qwen)
                                                                   '-- llama:8080     (inkling)
```

Pachimari has 6 GB of VRAM, so only one backend runs at a time. The hostname is `ai.kornoglab.fr`: `chat.kornoglab.fr` is Matrix/Element and is not touched. Ollama and llama-server are also published on
`127.0.0.1` only, for `llm-bench`. The service is best effort: pachimari is often off or busy, and Traefik answers
502/504 then (see `docs/potential-services.md`, row 13, for the "optional backend" idea).

It is deployed by the Ansible role `llm_stack`, as an **opt-in play** (like `ymir_stack`): a normal `site.yml` run
never touches the desktop. Pachimari is in the inventory group `gaming` with a local connection; its settings are in
`ansible/host_vars/pachimari.yml`.

## The machine (checked 2026-12-26)

Bazzite 45.20261221 (Kinoite, KDE), RTX 2060 with 6 GB of VRAM, NVIDIA driver 580.196.11, `nvidia-ctk` at
`/usr/bin/nvidia-ctk`, `/etc/cdi/nvidia.yaml` already present, SELinux **enforcing**, **Podman 6.2.1**, no Docker,
1.1 TB free. RAM: 15 GB in total, about 8 GB free with the desktop running. Bazzite is built around Podman, so
the role uses it:

- containers run as **rootful Podman**, described as **Quadlet** units in `/etc/containers/systemd/`
  (`llm.network`, `ollama.container`, `llama.container`, `open-webui.container`), so they are plain systemd
  units (`ollama.service`, `llama.service`, `open-webui.service`). The keys used (`Image`, `Network=llm.network`,
  `PublishPort`, `Volume`, `EnvironmentFile`, `Environment`, `AddDevice`, `SecurityLabelDisable`, `Exec`,
  `ContainerName`) are all current Quadlet keys; see "What was and was not tested" for how this was checked;
- the GPU is passed with **CDI** (`AddDevice=nvidia.com/gpu=all`), from `/etc/cdi/nvidia.yaml`. It already exists
  here, so the role generates nothing and installs no boot-time refresh unit (see section 8);
- SELinux stays enforcing: bind mounts get `:z`, and the two GPU containers run with
  `SecurityLabelDisable=true` (the usual way to let a container open `/dev/nvidia*`; variable
  `llm_stack_gpu_label_disable`);
- nothing is layered with `rpm-ostree` and nothing is installed on the host system.

## What the role does and does not do

Does: checks the driver, Podman with Quadlet and `nvidia-ctk`; generates `/etc/cdi/nvidia.yaml` if no
`nvidia.com/gpu=all` device exists (and then adds a boot-time unit that regenerates it, because a driver update
makes the spec stale); creates `/opt/llm` (generated Open WebUI secret, mode 0600, never in git) and `/srv/llm`
(models, Ollama store, Open WebUI data); writes the Quadlet units; installs `llm-switch` and `llm-bench`, a sudoers rule that lets your user run `llm-switch on`, `on qwen`,
`on inkling` and `off` as root without a password (those four argument lists only, checked with `visudo`), and the
two KDE launchers; pre-pulls the three images (pinned by tag and digest in the role defaults); pulls `qwen3:8b`.
The Inkling GGUF (about 11 GB) is downloaded only with `llm_stack_download_inkling: true`. Nothing runs
afterwards: you start it with `llm-switch on`.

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

Needs about 15 GB free under `/srv` and `/var` (Qwen 5 GB, three images, Open WebUI data); add 11 GB for Inkling.

## 2. Install

From `ansible/` on pachimari. Look first, then a first pass without the large downloads:

```bash
cd ansible
ansible-playbook site.yml --limit pachimari --tags llm -K --check --diff
ansible-playbook site.yml --limit pachimari --tags llm -K \
  -e llm_stack_pull_images=false -e llm_stack_pull_qwen=false
```

`--limit pachimari` is required: without it the `always`-tagged connection checks of the guest plays run too.
Then the full run (several GB of images plus the 5 GB Qwen model: use `tmux`; it resumes and is safe to repeat):

```bash
ansible-playbook site.yml --limit pachimari --tags llm -K
```

Useful variables (in `host_vars/pachimari.yml` or `-e`): `llm_stack_inkling_gguf`, `llm_stack_inkling_n_cpu_moe`,
`llm_stack_context`, `llm_stack_download_inkling`, `llm_stack_desktop_copies` (also put the launchers on `~/Desktop`), `llm_stack_webui_bind` (already the LAN
address). All of them, commented: `ansible/roles/llm_stack/defaults/main.yml`.

Check afterwards: `llm-switch status` (all three `inactive`), `ls ~/.local/share/applications/ai-chat-*.desktop`, `ls /etc/containers/systemd`,
`systemctl cat ollama.service | head -20` (the unit generated from the Quadlet file).

## 3. Test Qwen (Ollama)

```bash
llm-switch on
sudo podman exec ollama nvidia-smi                  # must list the GPU: proves CDI works
curl -s localhost:11434/api/generate -d '{"model":"qwen3:8b","prompt":"Say hi in French","stream":false}' | head -c 300
nvidia-smi --query-gpu=memory.used --format=csv     # model loaded after the call
journalctl -u ollama -n 30 --no-pager               # when something fails
```

## 4. First start of Open WebUI

Open `http://192.168.0.33:3000` and create the admin account (the first signup becomes admin). Then:

- Admin Settings, General: switch **Enable New Sign Ups** off.
- Admin Settings, Connections: Ollama `http://ollama:11434`. (OpenAI `http://llama:8080/v1` with key `none` is only
  needed for Inkling.) The container environment is only read on the first start; change these here afterwards.
- Chat with `qwen3:8b`.

## 5. Inkling (llama.cpp), opt-in

**RAM warning.** The IQ3_S file is 11 GB and the experts sit mostly in system RAM. Pachimari has 15 GB, with
about 8 GB free under the desktop, so this is too tight: expect swapping. Not part of the default setup. If you try
it, use the smaller `Q2_K_XL` file (`llm_stack_inkling_gguf: Inkling-2-Mini-GSQ-RCO-Q2_K_XL.gguf`), close the
browser and games, and watch `free -h`. Enable it with `llm_stack_download_inkling: true` and re-run the play
(`--tags llm_models`); then:

```bash
llm-switch on inkling
journalctl -u llama -f                  # wait for "server is listening"; loading about 11 GB takes a while
curl -s localhost:8080/v1/models | head -c 300
nvidia-smi --query-gpu=memory.used --format=csv
```

Reload the Open WebUI page: the Inkling model replaces `qwen3:8b` in the picker (that backend is stopped).

Tuning VRAM: while it generates, `nvidia-smi` should show roughly 5 to 5.5 GB used. If it is far below, lower the
number of layers whose experts stay in RAM: set `llm_stack_inkling_n_cpu_moe: 18` in `host_vars/pachimari.yml`,
re-apply with `--tags llm_config` (a running unit is restarted with the new flags). Out of memory: raise the
number again. RAM tight: use `Q2_K_XL` or `IQ2_S` (`llm_stack_inkling_gguf`, then re-run the play to download it).

## 6. Compare the two

```bash
llm-switch off && llm-bench --baseline              # desktop-only GPU/RAM usage
llm-switch on && llm-bench qwen
llm-switch on inkling && llm-bench inkling       # only if you enabled Inkling
```

Reports land in `./results/<backend>-<date>.md`: speed, peak VRAM/RAM, and every answer. Read them side by side.
Make the thinking comparable: Qwen3 thinks by default, Inkling runs at `--reasoning-effort medium` (try
`llm-bench inkling --effort low`). The automatic pass/fail checks are crude, read the answers. The RAM figure
under-counts memory-mapped weights: also watch `free -h` and `sudo podman stats`.

## 7. Start and stop it

You start the chat yourself; nothing detects whether you are at the desktop.

- KDE: the launchers **AI chat: start** and **AI chat: stop** are in the application menu (search "AI chat"; they
  live in `~/.local/share/applications`). Each runs `llm-switch` and shows a desktop notification with the result
  and the URL. With `llm_stack_desktop_copies: true` they are also on `~/Desktop`.
- Terminal, from anywhere you are logged in as your user:

```bash
llm-switch on              # Qwen (default) + Open WebUI; waits until Open WebUI answers, prints the URL
llm-switch on inkling      # the other backend, if enabled (stops Ollama first to free the VRAM)
llm-switch off             # stops everything, frees the GPU and the RAM
llm-switch status
```

`--notify` adds the desktop notification (the launchers use it). Starting and stopping system units needs root:
`llm-switch` calls itself through `sudo -n`, and `/etc/sudoers.d/llm-switch` allows only `llm-switch on`,
`llm-switch on qwen`, `llm-switch on inkling` and `llm-switch off` for your user. The script has no state file.

`llm-switch` is the single entry point, so another trigger can call the same command later without any change here:
a KDE keyboard shortcut, or a Home Assistant button that runs `ssh <user>@192.168.0.33 llm-switch on` (and `off`).
Not built: this guide does not set up either of them (an SSH key and a restricted command for Home Assistant would
be their own change).

## 8. After a driver update

A Bazzite update that changes the NVIDIA driver leaves `/etc/cdi/nvidia.yaml` describing the old libraries. The
role installed `llm-cdi-refresh.service` (only when it generated the spec itself, which was not the case here) which regenerates it at every
boot. If containers fail to start after an update: `sudo nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml`.

## 9. Cutover: the LAN service

The route is prepared but not live (`rproxy/traefik/pending/routes-pachimari.yml`, same convention as
`routes-z2m.yml`). It serves `ai.kornoglab.fr` behind the `lan-vpn` middleware (LAN and WireGuard only, defined in
`routes-matrix.yml`, as `routes-mealie.yml` uses it). Start the chat first (`llm-switch on`). Once Open WebUI answers on `http://192.168.0.33:3000` **from another machine of the LAN**
(`curl -sI http://192.168.0.33:3000` from rproxy or your laptop: if it hangs, the Bazzite firewall is in the way,
check `sudo firewall-cmd --list-all`):

```bash
git mv rproxy/traefik/pending/routes-pachimari.yml rproxy/traefik/dynamic/
cd ansible && ansible-playbook site.yml --limit rproxy --tags stacks -K
```

Then add the UniFi Local DNS A record `ai.kornoglab.fr` -> `192.168.0.21`, and test:
`curl --resolve ai.kornoglab.fr:443:192.168.0.21 https://ai.kornoglab.fr/`. Add the record to the "Current
records" table of `docs/homelab.md`. Rollback: `git mv` the file back to `pending/`, re-apply, delete the DNS record.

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
| `llama` exits, log mentions architecture `inkling2_loop` | llama.cpp image older than build b12611: the pinned `server-cuda-b13719` is newer; if you changed it, pin a newer tag in `llm_stack_llama_image` |
| `llama` out of memory at start | `llm_stack_inkling_n_cpu_moe` too low for the VRAM left: raise it, or smaller quant, or lower `llm_stack_context` |
| Open WebUI cannot reach a backend | the `llm` network: `sudo podman network ls`; backend stopped; Admin Settings, Connections |
| Very slow Inkling | most experts in RAM: expected; tune `n_cpu_moe`, try a smaller quant, lower the reasoning effort |
| `llm-switch on` says `Failed: ... sudo` | the sudoers rule is missing or does not match the arguments: section 7 |
| `llm-switch on inkling` fails with "Inkling file missing" | `llm_stack_download_inkling` was false: section 5 |
| Launcher shows no notification | `notify-send` (libnotify) missing: the command still works, read `llm-switch status` |
| `llm-switch` asks for a password | the sudoers rule is missing: re-run with `--tags llm_config` (`llm_stack_sudoers: true`) |

Roll back: `llm-switch off`, then remove `/etc/sudoers.d/llm-switch`, `/usr/local/bin/llm-switch`, the two `ai-chat-*.desktop` files, and the four files
`llm.network`, `ollama.container`, `llama.container`, `open-webui.container` from `/etc/containers/systemd/` and run
`sudo systemctl daemon-reload`. Data stays in `/srv/llm`; images: `sudo podman image prune -a`.

## What was and was not tested

The first version (2026-12-11) was tested in a sandbox (Ubuntu, no GPU, no systemd) with fake `nvidia-smi`,
`nvidia-ctk` and `systemctl`. This version (2026-12-26) checked only on the controller, nothing installed or run on
pachimari beyond read-only facts: playbook `--syntax-check`, `ansible-lint`, the rendered `llm-switch` script and
sudoers file (`visudo -c`), the Quadlet units with the Podman Quadlet generator in dry-run mode, and
`renovate.json` as JSON. **Not tested**: the real GPU and CDI, SELinux behaviour, image pulls, the Ollama pull,
the KDE launchers and notifications, `llm-switch` through sudo on pachimari, Open WebUI behind Traefik, Inkling
on the real file, and the Renovate regex against the Renovate bot (check the Dependency Dashboard after the first
Monday run). Expect to fix small things on first contact.
