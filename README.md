# media-stack

Self-hosted media automation stack for a 24/7 Ubuntu laptop. Tracks followed TV
shows and movies automatically, downloads via torrent, and stores the finished
library directly in Google Drive — where a Jellyfin instance (on a second
machine) serves it.

```
Sonarr (TV) / Radarr (movies)
   │  searches via Prowlarr (Knaben, ThePirateBay)
   ▼
Deluge (torrent engine, Docker) ── downloads to ~/Downloads/unfinished
   │
   ▼
Sonarr/Radarr import: rename + move into rclone mount of gdrive:media
   ▼
Google Drive (library: gdrive:media/{tv,movies})
   ▼
Jellyfin (other machine, its own rclone mount) → playback
```

Seerr (web UI) sits on top for browsing/requesting from any device via Tailscale.

## Services

| Service  | Image | Port | Purpose |
|----------|-------|------|---------|
| deluge   | lscr.io/linuxserver/deluge | 8112 (web), 58846 (daemon) | Torrent engine; *arr apps talk to the web API on 8112 |
| prowlarr | lscr.io/linuxserver/prowlarr | 9696 | Indexer manager, syncs indexers into Sonarr/Radarr |
| sonarr   | lscr.io/linuxserver/sonarr | 8989 | TV automation; library root = cloud mount `tv/` |
| radarr   | lscr.io/linuxserver/radarr | 7878 | Movie automation; library root = cloud mount `movies/` |
| seerr    | ghcr.io/seerr-team/seerr | 5055 | Request/discovery UI for Jellyfin (successor of Jellyseerr/Overseerr) |
| lidarr   | lscr.io/linuxserver/lidarr | 8686 | Music automation; library root = cloud mount `music/`; Deluge label `lidarr`; rename OFF (never touches the Picard-tagged library) |
| aurral   | ghcr.io/lklynet/aurral | 3001 | Music request/discovery UI on top of Lidarr (Lidarr ONLY: no slskd/Soulseek, no Flow downloads, no local library mode) |

Music flow: **Aurral** (port 3001; request/discovery UI) → **aurral-bridge**
(scripts/aurral-bridge, 5-min user timer) → **Lidarr** → Prowlarr (Knaben/TPB
music categories) → Deluge (label `lidarr`, VPN/kill switch/ClamAV) → Lidarr
imports into `gdrive:media/music` → Jellyfin.

Aurral v3 has NO Lidarr download path of its own — its download sources
(yt-dlp, slskd/Soulseek, deemix, Tidarr, qBittorrent) are all deliberately
DISABLED, so a request in Aurral only marks an album as monitored in its
library. The bridge forwards monitored albums to Lidarr (artists added
unmonitored, so one request never mass-grabs a discography), retries 8 runs,
then parks the request with an ntfy alert. State:
`~/.local/state/aurral-bridge.json`. Auth: read-only `bridge` user in Aurral
(credentials in stack-alerts.env). Lidarr's AlbumSearch command crashes
(NullReferenceException) on unmonitored artists — the bridge uses interactive
search + explicit grab (GET `/api/v1/release?albumId=N`, POST `/api/v1/release`).
With rename OFF, Lidarr preserves the release's folder layout on import, so
imports can land at artist-root instead of `Artist/Album/`; check new imports
and move them into an album folder if needed.

## Repo contents

| Path | What it is |
|------|-----------|
| `compose/compose.yaml` | The full Docker Compose stack (all five services) |
| `systemd/rclone-media.service` | User service mounting `gdrive:media` at `~/mnt/gdrive-media` with FUSE (`--allow-other`), VFS write cache — Sonarr/Radarr library root |
| `systemd/todrive.service` + `.timer` | Pre-existing pipeline: every 5 min `rclone move ~/dropbox/*` → `gdrive:media/*` (manual/other content) |
| `deluge/autoadd.conf` | Deluge AutoAdd plugin config: watches `~/torrents-incoming` for `.torrent`/`.magnet` files |
| `scripts/addtorrents` | Legacy helper to push `.torrent` files into the watch folder (pre-AutoAdd era; kept for reference) |
| `scripts/aurral-bridge` | Aurral → Lidarr request bridge: forwards album requests made in Aurral to Lidarr (see music flow above) |
| `scripts/triage-router` | Triage router (see below): classifies loose files in `~/Downloads/unsorted` and imports them via the *arr manual-import APIs |
| `scripts/clamav-scan` | Malware scan hook for Deluge's Execute plugin (see below) |
| `scripts/health-check` | Watchdog loop run by the `health` compose container (service checks, indexer status, mount, VPN, ntfy alerts, healthchecks.io ping) |
| `scripts/backup-configs.sh` | Nightly encrypted config backup to `gdrive:backups/media-stack` (14-day retention) |
| `scripts/vpn-killswitch.sh` | Firewall kill switch: blocks Deluge from WAN egress outside the VPN |
| `systemd/backup-configs.service` + `.timer` | User units running the nightly backup at 03:30 |
| `systemd/vpn-killswitch.service` | SYSTEM-level unit installing the kill-switch rule (sudo install) |
| `systemd/adguardvpn.service` | SYSTEM-level VPN unit (auto-connect at boot; sudo install) |
| `sysctl/99-disable-ipv6.conf` | SYSTEM-level sysctl: IPv6 disabled host-wide — IPv6 bypassed the VPN (v4-only kill switch) whenever the tunnel dropped. Install: `sudo cp ~/src/media-stack/sysctl/99-disable-ipv6.conf /etc/sysctl.d/ && sudo sysctl --system` |

## Key paths on the host

- `~/docker/{deluge,prowlarr,sonarr,radarr,seerr}/config` — container configs (back these up; they hold the API keys and app state)
- `~/torrents-incoming` — universal manual entry point: drop `.torrent` or `.magnet` files here
- `~/Downloads/unfinished` — Deluge download location
- `~/mnt/gdrive-media` — rclone mount = the cloud library
- `~/dropbox/*` — staging folders shipped to the cloud by todrive.timer

## Everyday use

- **Follow a show**: add it in Sonarr (or request it in Seerr). New episodes appear in Jellyfin automatically.
- **One-off download**: `scp *.torrent laptop:torrents-incoming/` — AutoAdd picks it up within 5s. Magnet URIs go in a `.magnet` text file.
- **Pause everything**: Deluge web UI (`:8112`) → select all → Pause.

## Adding content manually

Three routes, depending on what you have:

- **One-off torrents / magnets** — drop them in `~/torrents-incoming`. AutoAdd picks
  them up within ~5 seconds (`.torrent` files as-is; magnet URIs in a text file named
  `something.magnet`). The download lands in Deluge like any other. This works for
  books, music and audiobook torrents too: the triage router routes finished
  audio (`.mp3/.flac/.m4a/.m4b`) and ebook (`.epub/.pdf/.mobi/.azw3`) files into
  `~/dropbox/{music,audiobooks,books}` (audiobook chapters grouped per book),
  and the todrive timer ships them to the cloud library.
- **Loose video files already on disk** — put them in `~/Downloads/unsorted` and let the
  **triage router** handle them (see below): it classifies TV vs movie with guessit and
  hands the file to Sonarr's or Radarr's manual-import API, which matches the show,
  renames it properly and moves it into the cloud library. If classification fails, the
  file is moved to `~/Downloads/unsorted/_review` — handle those by hand in the Sonarr UI
  (Wanted → Manual Import) or ask in chat.
- **A specific season of a show** — request just that season in Seerr (per-season
  requests only monitor the requested season; old seasons are never auto-grabbed).

### Triage router (`scripts/triage-router`)

Runs every 5 minutes via `triage-router.timer` (systemd **user** units, like `todrive`).
Watches `~/Downloads/unsorted`:

- video files → guessit classifies episode vs movie → Sonarr / Radarr manual-import API
  → renamed + moved into `~/mnt/gdrive-media/{tv,movies}`
- audio/ebook files → routed straight into `~/dropbox/{music,audiobooks,books}`
  (`.m4b` and chapter-pattern files are treated as audiobooks and grouped per
  book) → todrive timer ships them to `gdrive:media/*`
- files belonging to active/seeding Deluge torrents are always left in place
- torrents added by an *arr app carry a Deluge **label** (`sonarr`, `radarr`;
  the Label plugin is enabled and each *arr download client sets its label).
  Labelled torrents are never touched by the router — their app owns the import
- a completed **unlabelled** torrent (e.g. a book/music torrent dropped into
  `~/torrents-incoming`) is left alone while it seeds (240 min seed-time limit
  auto-pauses it); once paused, the router routes its audio/ebook files into
  the dropbox flow above
- anything unmatched → `~/Downloads/unsorted/_review` + a log line

Safety: it never deletes anything, and it never imports a file the *arr app rejects.

## Malware scanning (ClamAV + Execute plugin)

Every completed download is virus-scanned automatically, whatever route it came in
(Sonarr/Radarr grab, or a manual drop in `~/torrents-incoming` — the scan fires on
Deluge's "Torrent Complete" event, which covers both).

Setup (already in place; documented for rebuilds):

1. Host: `sudo apt install clamav clamav-daemon` — the clamd daemon listens on
   `/var/run/clamav/clamd.ctl`. Definitions update via `clamav-freshclam`
   (enable it: `sudo systemctl enable --now clamav-freshclam`).
2. The deluge container mounts the clamd socket, the repo's `scripts/` (ro) and
   `~/quarantine`; secrets (ntfy topic, Deluge password, *arr API keys) come from
   `~/.config/stack-alerts.env` via compose `env_file` (never commit that file).
3. `scripts/clamav-scan` speaks the clamd INSTREAM protocol directly from inside
   the container (no clam binaries needed there) and is registered in Deluge's
   Execute plugin for the "Torrent Complete" event (`/scripts/clamav-scan`).

On a **clean** scan it exits silently. On a **detection** it:

- moves the flagged files to `~/quarantine/<timestamp>/` (never deletes anything),
- removes the release from Sonarr/Radarr via queue-removal with `blocklist=true`
  (which also removes the torrent from Deluge and makes the *arr re-grab a clean
  release automatically; torrents not tracked by an *arr are removed from Deluge
  directly via the web API),
- sends an **ntfy alert** naming the torrent and the signature — subscribe to the
  topic in `~/.config/stack-alerts.env` (`NTFY_URL`) on your phone to receive these.

Standalone use: `scripts/clamav-scan --path DIR [--name NAME] [--torrent-id ID]`.
Log: `~/.local/state/clamav-scan.log` (host) / stderr captured into `deluged.log`.

Gotcha: files larger than 100 MB are **skipped** (logged, treated as clean).
clamd's default `MaxStreamSize`/`MaxScanSize` (25/100 MB) aborts INSTREAM
transfers of bigger files, and the dangerous payloads (fake `.exe`s, zips,
scripts) are small while video containers are inert. Override the limit with
`CLAMAV_MAX_FILE_MB` in the environment, or raise clamd's limits in
`/etc/clamav/clamd.conf` for full scans of multi-GB files.

## Restore / rebuild on a new machine

1. Install Docker (native engine) + compose plugin; add user to `docker` group.
2. Install rclone; restore `~/.config/rclone/rclone.conf` (holds tokens — never commit).
3. Restore `~/.config/stack-alerts.env` (ntfy topic, Deluge web password, *arr API keys,
   backup passphrase) — or recreate it; never commit this file. From the nightly backup:
   `source ~/.config/stack-alerts.env && openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000
   -pass env:BACKUP_PASSPHRASE -in media-stack-configs-<ts>.tar.gz.enc | tar xz -C ~`.
4. Restore `~/docker/*/config` dirs and drop this repo's `compose/compose.yaml` in place; `docker compose up -d`.
5. Install the systemd user units: copy `systemd/*` to `~/.config/systemd/user/`, `systemctl --user daemon-reload && systemctl --user enable --now rclone-media.service todrive.timer triage-router.timer backup-configs.timer`.
6. Ensure `/etc/fuse.conf` contains `user_allow_other` (needed for the rclone FUSE bind-mounts into containers).
7. VPN: install AdGuard VPN CLI to `/opt/adguardvpn_cli/` and login once as the `chris` user
   (token lands in `~/.local/share/adguardvpn-cli`); then `sudo cp systemd/adguardvpn.service
   /etc/systemd/system/ && sudo systemctl daemon-reload && sudo systemctl enable --now adguardvpn`.
8. Kill switch: `sudo cp scripts/vpn-killswitch.sh /usr/local/sbin/ && sudo cp
   systemd/vpn-killswitch.service /etc/systemd/system/ && sudo systemctl daemon-reload &&
   sudo systemctl enable --now vpn-killswitch` — blocks the deluge container (172.20.0.10)
   from egress via eno1, so torrent traffic only leaves through the VPN tunnel.
9. ClamAV: `sudo apt install clamav clamav-daemon && sudo systemctl enable --now clamav-freshclam`.
   Deluge's Execute plugin (already in the restored config) runs `scripts/clamav-scan` on every
   completed download.

## Monitoring, backups, kill switch

- **Health service** (`scripts/health-check`, compose `health` container, host network):
  every 60s checks HTTP on all five stack UIs + Jellyfin, queries Sonarr/Radarr `/health`,
  Prowlarr indexer status (catches silently-failed indexers — the 11 Dec 6-hour outage),
  the rclone mount (canary path) and the VPN (tun0 presence, optional egress IP vs
  `EXPECTED_VPN_EGRESS` in the env file). Failures alert via ntfy with a 30-minute
  per-check cooldown. If `HEALTHCHECKS_URL` is set in the env file, it pings healthchecks.io
  every 5 minutes as a dead-man's-switch (`/fail` when unhealthy).
- **Nightly backup** (`backup-configs.timer`, 03:30): tar of `~/docker/*/config` (minus logs)
  + `rclone.conf` + `stack-alerts.env`, openssl AES-256 encrypted (passphrase:
  `BACKUP_PASSPHRASE` in the env file), uploaded to `gdrive:backups/media-stack/`,
  14-day retention. Restore drill verified (decrypt + list works).
- **VPN kill switch** (`systemd/vpn-killswitch.service`, needs one-time sudo install):
  blocks the deluge container's traffic from leaving via eno1 — if the VPN drops, Deluge
  goes offline instead of leaking over the home connection.

## Notes & gotchas

- **Naming** (phase 11): Sonarr renames new imports to `Series Title - S00E00 - Episode Title {Quality Full}`; Radarr to `Movie Title (Release Year) {Quality Full}`. Applies to NEW imports only — pre-existing library files keep their original names. Both enabled in each app's `/config/naming` API/UI.
- **VPN required**: indexers (EZTV geo-blocked in UK) and torrent traffic go through AdGuard VPN CLI in TUN mode. Auto-connects at boot via the **system-level** `adguardvpn.service` (see `systemd/adguardvpn.service` — installs to `/etc/systemd/system`, runs as root with `HOME=/home/chris` so it reuses the existing credential token). Manual on/off is done via the **desktop VPN button** (github.com/chriscarnold/adguard-button-ubuntu — a Tkinter front end for `systemctl start/stop adguardvpn`, status + exit location, confirm dialog on turn-off) or plain `systemctl start/stop adguardvpn`; it is passwordless for user chris via `polkit/49-adguardvpn.rules` (install to `/etc/polkit-1/rules.d/`). The button never calls the CLI directly — a user-side CLI cannot control the root tunnel.
- **Deluge web UI password**: changed from the default (phase 12); the *arr download clients use it — it lives in the password manager only, never in this repo.
- Fresh torrents (magnets) can sit at 0 peers for a few minutes before DHT bootstraps through the VPN — patience or a `queue_top` + `force_reannounce` via the API speeds them up. Public indexers sometimes carry fake releases (a `.exe` disguised as an episode was caught by Sonarr's executable-file check) — prefer Knaben listings over TPB when grabbing manually.
- `*arr` apps connect to Deluge via its **web API (8112)**, not the daemon RPC port.
- Deluge queue limits intentionally kept at 5 active downloads/seedings — top-priority a torrent instead of raising limits.
- Seerr replaced Jellyseerr (teams merged, 2026); any older request-app references should use docs.seerr.dev.
- Secrets live only in `~/docker/*/config` and `~/.config/rclone/rclone.conf` — this repo is safe to keep anywhere.

Full design history and operational runbook: Confluence → "Torrent Automation Stack (Laptop) — Design & Build Plan" (Runbooks and Infra space).
