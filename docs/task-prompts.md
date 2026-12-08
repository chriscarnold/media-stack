# Task prompts for media-stack follow-ups

Paste **Prompt 0** (CLAUDE.md — picked up automatically) at the start of each Claude Code
session, then run the task prompts in order. Each task prompt is self-contained.

Run order: 1, 2 (minutes each) then 3 (needs a reboot), then 4, 5, 6, 7, 8.
Prompts 3 and 7 pause for user action (reboot / confirmation) by design.

---

## Prompt 1 — Fix queue starvation (GitHub issue #1)

Task: new requests get stuck at the bottom of the Deluge queue.

Problem: when Sonarr or Radarr adds a torrent, it lands at the bottom of the queue. With the
5-active limit, new requests can be blocked behind long-running seeds and never start.

Fix:
1. In the Deluge web UI (localhost:8112), open Preferences -> Queue and enable the option that
   queues NEW torrents to the TOP of the queue ("Queue new torrents to top"). Apply.
2. Check whether Sonarr/Radarr have a per-download-client priority setting for Deluge that would
   also help; set it if it exists and is safe.
3. Verify: add a harmless test .torrent to ~/torrents-incoming and confirm AutoAdd picks it up
   and it enters the queue at (or near) the top, then remove the test torrent and its data.
4. This is a Deluge config change, not a repo file - nothing to commit unless you had to change
   compose.yaml. If autoadd.conf or compose changed, commit to ~/src/media-stack.
5. Post a short comment on GitHub issue #1 describing the fix, then close it.

---

## Prompt 2 — Change the Deluge web password (phase 12)

Task: the Deluge web UI password is still the default "deluge". Change it (phase 12).

Steps:
1. In the Deluge web UI (localhost:8112): Preferences -> Interface -> change the web UI password
   to a strong generated password. Show me the password so I can store it in my password manager
   (do NOT write it anywhere in the repo or commit it).
2. IMPORTANT: Sonarr and Radarr authenticate to Deluge via the web API on 8112 using that same
   password. Update the Deluge download client entries in Sonarr (Settings -> Download Clients)
   and Radarr with the new password, then use "Test" in each app to confirm connectivity.
3. Verify end-to-end: trigger a manual search + grab of any monitored episode in Sonarr and
   confirm the torrent actually appears in Deluge.
4. Nothing to commit (passwords never go in the repo). Confirm the *arr "Test" buttons pass.

---

## Prompt 3 — VPN auto-connect at boot (phase 10)

Task: make AdGuard VPN auto-connect at boot so the stack survives reboots unattended (phase 10).

Current state: /opt/adguardvpn_cli/adguardvpn-cli must be connected for indexers and torrent
traffic. It is started manually from a desktop vpn-button and does not auto-connect.

Build:
1. Create a systemd SYSTEM service (e.g. /etc/systemd/system/adguardvpn.service) that connects
   the CLI at boot: After=network-online.target, Wants=network-online.target, and a restart
   policy so it retries if the tunnel drops. Run it as root (TUN device needs it).
2. Handle the login/token state: check how adguardvpn-cli stores its credentials (usually
   /root/.local/share/adguardvpn_cli or similar) and make sure the service can connect
   non-interactively. If the CLI needs an interactive login, tell me and stop.
3. Enable the service, start it, and verify: `adguardvpn-cli status` shows connected, and the
   public egress IP is the VPN exit (compare curl ifconfig.me before/after).
4. Disable the old desktop vpn-button startup path so the two don't fight; tell me what you
   changed there.
5. Reboot-test: ask me to reboot, then after reboot verify the VPN is up, Prowlarr indexer
   queries succeed, and a test download flows. Do not declare done before this passes.
6. Commit the new unit file to ~/src/media-stack under systemd/ (note in the commit that it is
   a system-level unit, unlike the existing user units) and update the README's VPN note.

---

## Prompt 4 — Stop full-series grabs (GitHub issue #2)

Task: requesting a series that already started pulls ALL old seasons (issue #2). I only want
new/unseen content by default.

Steps:
1. In Seerr, check how I request specific seasons: confirm the per-season request flow works
   against Sonarr (request one season of a test show, not the whole series).
2. In Sonarr, review the series "Monitor" options. For shows I follow going forward, set
   monitoring so only the latest/new seasons are monitored (e.g. "Latest season" or per-season
   monitoring) instead of "All episodes". Apply sensible defaults to existing monitored series
   WITHOUT triggering mass grabs of old seasons - show me the list of affected series first and
   wait for my confirmation before applying.
3. Verify: request a season of a test show via Seerr and confirm only that season is grabbed.
4. Post a short comment on GitHub issue #2 describing the configured behaviour, then close it.

---

## Prompt 5 — Enable episode renaming (phase 11)

Task: enable "Rename Episodes" so imports become "Series S01E01 - Title.mkv" instead of scene
names (phase 11).

Steps:
1. In Sonarr: Settings -> Media Management, enable Rename Episodes, with a standard scheme
   like "Series Title - S00E00 - Episode Title" and quality in the filename. Do the equivalent
   in Radarr for movies ("Movie Title (Year)").
2. Renaming applies to NEW imports only - do not mass-rename the existing library.
3. Verify with a real new import (or a re-import of a test file) that the file lands in
   ~/mnt/gdrive-media/tv with the new naming, and that Jellyfin's next scan picks it up.
4. Nothing to commit unless compose changed; note the new naming scheme in the README.

---

## Prompt 6 — Manual intake workflow + triage router (GitHub issue #3 / phase 8)

Task: two parts, in order (issue #3 + phase 8).

PART A - document manual intake (do this first, it is quick):
1. Write a short "Adding content manually" section for the README covering:
   - one-off torrents/magnets: drop into ~/torrents-incoming (AutoAdd picks up within ~5s);
   - loose video files: use Sonarr's Manual Import (Wanted -> Manual Import, or the API) pointing
     at the file's location, then let it move+rename into the rclone mount;
   - a specific season of a show: request just that season in Seerr (see issue #2 fix).
2. Commit the README change.

PART B - build the triage router (phase 8):
3. Create scripts/triage-router: a script that watches ~/Downloads/unsorted (systemd user timer,
   every 5 min, like todrive.timer). For each video file: use guessit (pip install guessit) to
   classify TV episode vs movie; TV -> offer it to Sonarr's manual import API, movies -> Radarr's;
   unmatched files get moved to ~/Downloads/unsorted/_review for me to handle.
4. It must never delete anything, and must not import a file Sonarr/Radarr rejects - just leave
   it in _review with a log line.
5. Add the script + .service + .timer to the repo (scripts/ and systemd/), install the user
   units, enable the timer.
6. Verify: place one TV episode and one movie file in ~/Downloads/unsorted, run the timer, and
   confirm both land correctly in the rclone mount with proper names.
7. Post a comment on GitHub issue #3 pointing at the README section and the router, then close it.

---

## Prompt 7 — Old Baylen torrents cleanup (phase 9)

Task: remove pre-migration duplicate torrents from the Deluge queue (phase 9).

Background: when Deluge was migrated into the container, 43 torrents + resume data came over.
Some Baylen Out Loud torrents are duplicates of episodes already imported to the cloud library.

Steps:
1. List the Deluge queue and identify Baylen Out Loud torrents that duplicate already-imported
   episodes (check ~/mnt/gdrive-media/tv for what exists).
2. Show me the list of torrents you propose to remove, and WAIT for my confirmation before
   removing anything.
3. On confirmation: remove them from Deluge. Keep the downloaded files on disk unless I say
   otherwise (remove torrent only, not data).
4. Verify the queue is clean and no wanted content was lost.

---

## Prompt 8 — Wrap-up: sync docs and repo

Task: final sync after the previous tasks are done.

Steps:
1. In ~/src/media-stack: review all uncommitted changes, check the diff for any secret
   (API keys, tokens, rclone.conf content) and then commit with clear messages.
2. Update the README: VPN now auto-connects at boot, episode renaming enabled, triage router
   documented, Deluge password changed (do not record the password itself).
3. I will update the Confluence page afterwards - just give me a short bullet summary of what
   changed, which phases (8-12) are now complete, and which GitHub issues were closed, so I can
   paste it in.
