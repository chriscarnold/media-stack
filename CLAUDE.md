# Media-stack working context

You are working on a self-hosted media automation stack on a 24/7 Ubuntu laptop.
Treat this file as the source of truth.

## Architecture
- Docker Compose stack defined at `~/docker/compose/compose.yaml` (also version-controlled):
  deluge (web UI 8112, daemon 58846), prowlarr (9696), sonarr (8989), radarr (7878), seerr (5055).
  All containers `restart: unless-stopped`.
- Pipeline: Sonarr/Radarr search via Prowlarr (indexers: Knaben, ThePirateBay) -> Deluge downloads
  to `~/Downloads/unfinished` -> Sonarr/Radarr rename + import into the rclone mount -> Google Drive
  (`gdrive:media/{tv,movies}`) -> a Jellyfin instance on another machine serves it.
- Seerr (5055) is the request UI on top, connected to Jellyfin, Sonarr and Radarr. Remote access via Tailscale.
- `rclone-media.service` (systemd USER unit) mounts `gdrive:media` at `~/mnt/gdrive-media` with FUSE
  (`--allow-other`, vfs write cache). `/etc/fuse.conf` contains `user_allow_other`.
- `todrive.service` + `.timer` (user units): every 5 min, `rclone move ~/dropbox/*` -> `gdrive:media/*`.
- Deluge AutoAdd plugin watches `~/torrents-incoming` for `.torrent`/`.magnet` files (universal manual entry).
- VPN: AdGuard VPN CLI at `/opt/adguardvpn_cli/adguardvpn-cli`, full-tunnel TUN mode. Indexers and
  torrent traffic REQUIRE it (EZTV is UK-geo-blocked; Knaben needs it for reliability). It
  auto-connects at boot via the SYSTEM unit `adguardvpn.service` (see `systemd/adguardvpn.service`;
  the desktop VPN button is a systemctl front end for this unit — see polkit/49-adguardvpn.rules for its passwordless scope). A host firewall
  kill switch (`systemd/vpn-killswitch.service` + `scripts/vpn-killswitch.sh`, once installed with
  sudo) blocks the deluge container (fixed IP 172.20.0.10) from leaving via eno1, so torrent
  traffic can only go out through the tunnel.
- The *arr apps talk to Deluge via its WEB API on 8112 (not the daemon RPC on 58846).
- A `health` container (`scripts/health-check`) monitors all services, *arr /health, Prowlarr
  indexer status, the rclone mount and the VPN every 60s, and alerts via ntfy (topic/secrets in
  `~/.config/stack-alerts.env`, never committed). `scripts/clamav-scan` runs on every completed
  download via Deluge's Execute plugin.
- Nightly encrypted config backup: `backup-configs.service/.timer` (user units, 03:30) ->
  `scripts/backup-configs.sh` -> `gdrive:backups/media-stack/`, 14-day retention, passphrase in
  `~/.config/stack-alerts.env` (BACKUP_PASSPHRASE).

## Config repo
- Private GitHub repo `chriscarnold/media-stack`, local checkout at `~/src/media-stack`.
- Contains: `compose/compose.yaml`, `systemd/` (rclone + todrive units), `deluge/autoadd.conf`,
  `scripts/addtorrents`, README.md with the full runbook and restore procedure.
- HARD RULE: never commit secrets. API keys, rclone.conf and app state live only in
  `~/docker/*/config` and `~/.config/rclone/rclone.conf`. Check diffs before every commit.
- Any change you make to compose files, systemd units, scripts or Deluge plugin config must be
  committed to this repo with a clear message.

## Operational rules
- Keep Deluge queue limits as they are (5 active downloads/seedings). To unblock something,
  top-priority the torrent instead of raising limits.
- After any change, verify end-to-end before declaring done: the service responds, the *arr apps
  can still reach Deluge, and (for anything touching download/import) a real or test torrent flows
  all the way to the rclone mount.
- Full design history: Confluence page "Torrent Automation Stack (Laptop) - Design & Build Plan"
  (Runbooks and Infra space). Open work is tracked there and in the repo's GitHub issues
  (#1 queue starvation, #2 full-series grabs, #3 manual intake/triage router).
