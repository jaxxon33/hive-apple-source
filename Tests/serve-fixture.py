"""Deterministic, local-only API for simulator UI tests (port 18761)."""
import json
from threading import Event
from pathlib import Path
from urllib.parse import urlparse, parse_qs
import os
from datetime import datetime, timezone, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

tools_fixture = bool(os.getenv("HIVE_FIXTURE_TOOLS"))

now = datetime.now(timezone.utc).isoformat()
channels = [dict(channelId=f"channel-{i}", channelName=f"channel-{i:02}", channelType="channel",
                 status="needs_you", counts=dict(needs_you=1, in_flight=0, snoozed=0, settled=0), lastAt=now)
            for i in range(30)]
channels[-1].update(status="settled", counts=dict(needs_you=0, in_flight=0, snoozed=0, settled=1))
thread = dict(rootId="root", channelId="channel-0", channelName="channel-00", channelType="channel",
              rootAt=now, rootSnippet="Long post reader fixture", lastId="long-post", lastAt=now,
              lastLabel="Codex", lastSnippet="Long post reader fixture", status="needs_you",
              reportKind="question", count=1)
content = "START OF LONG POST\n\n" + "\n\n".join(
    f"Paragraph {i}. **Bold text**, @Owner and ordinary words stay together in a continuous post. "
    "The remote should scroll through this text without separate boxes or repeated author labels."
    for i in range(1, 21)) + "\n\nEND OF LONG POST"

cell_text_fixture = bool(os.getenv("HIVE_FIXTURE_CELL_TEXT"))
if cell_text_fixture:
    channels = [dict(channels[0], channelName="ui")]
    cell_threads = [
        dict(thread, rootId="car-adapter", rootSnippet="Find me a 12v car cigarette adapter and usb c cable that will power my new starlink mini", reportKind="done"),
        dict(thread, rootId="network-audit", rootSnippet="I want to tighten up security of my home network. I want a full audit and consider doing some upgrades.", reportKind="question", title="Home network security audit")
    ]

recent_fixture = bool(os.getenv("HIVE_FIXTURE_RECENT"))
if recent_fixture:
    older = (datetime.now(timezone.utc) - timedelta(hours=2)).isoformat()
    middle = (datetime.now(timezone.utc) - timedelta(hours=1)).isoformat()
    # Five busy projects, one with nothing open and two that went quiet.
    def ago(minutes):
        return (datetime.now(timezone.utc) - timedelta(minutes=minutes)).isoformat()
    def project(name, minutes, **extra):
        return dict(channels[0], **dict(dict(channelId=name.lower().replace(" ", "-"), channelName=name, lastAt=ago(minutes)), **extra))
    closed = dict(status="settled", counts=dict(needs_you=0, in_flight=0, snoozed=0, settled=4))
    recent_threads = [dict(thread, rootId="new-root", channelId="zulu", channelName="Zulu", channelType="dm", rootAt=middle, lastAt=middle,
                           rootSnippet="Newer root", lastSnippet="The second draft is ready to read.", reportKind="review"),
                      dict(thread, rootId="old-root", channelId="zulu", channelName="Zulu", channelType="dm", rootAt=older, lastAt=now,
                           rootSnippet="Newest reply", lastSnippet="Which of the two layouts do you want?")]
    kinds = [dict(reportKind="question"), dict(reportKind="done"), dict(reportKind="review"),
             dict(status="in_flight", reportKind=None), dict(reportKind=None),
             dict(status="in_flight", reportKind=None, waiting=dict(since=older, due=middle, overdue=True, source="report"))]
    titles = ["Pick a colour for the front door", "Backups finished without errors", "Review the garden watering plan before the weekend and say which beds to skip",
              "Order new tyres", "Plan the school holiday trip", "Waiting on the parts supplier", "Fix the squeaky gate",
              "Compare three quotes for the roof", "Tidy up the shared photo album", "Book the car service"]
    for p, name in enumerate(["bravo", "charlie", "delta", "echo"]):
        for i in range(10 if name == "delta" else 4):
            at = ago(10 + 30 * p + 7 * i)
            recent_threads.append({**thread, "rootId": f"{name}-{i}", "channelId": name, "channelName": name.capitalize(), "rootAt": at, "lastAt": at,
                                   "title": titles[(i + 3 * p) % len(titles)], "lastLabel": ["Codex", "Helper", "You"][i % 3],
                                   "lastSnippet": "Everything checked. Here is what I found and what is left to decide.", **kinds[(i + p) % len(kinds)]})
    channels = [project("Alpha", 120, **closed), project("Zulu", 0, channelType="dm"), project("Bravo", 10), project("Charlie", 40),
                project("Delta", 70), project("Echo", 100), project("Old one", 20000, **closed), project("Old two", 30000, **closed)]
    recent_order = [dict(c) for c in channels]
recent_moved = 0
recent_empty = None
recent_closed = None
recent_plain = None

image_fixture = bool(os.getenv("HIVE_FIXTURE_IMAGES"))
# Colon-separated PNG paths, so the viewer can be checked with any image shapes.
image_files = [Path(p) for p in os.getenv("HIVE_FIXTURE_IMAGE_FILES", "").split(":") if p] or \
    [Path(__file__).with_name("screenshot-fixture.png")]
images = {"https://relay.example/media/" + "abcdef0123456789"[i] * 64 + ".png": path for i, path in enumerate(image_files)}
drive_url = "https://drive.google.com/file/d/1PromoAAAAAAAAAAAAAAAAAAAAAAAAAAA/view"
if image_fixture:
    # TV checks a short caption. Keep both Drive links for the video and document preview test.
    document_url = "https://drive.google.com/file/d/1DocumentAAAAAAAAAAAAAAAAAAAAAAAA/view"
    content = f"Screenshot attached. [Promo]({drive_url}?usp=drivesdk) and [document]({document_url})."
drive_ranges = []

# Hold the first refresh after a write until the reader test makes its next choice.
advance_fixture = False
advance_waiting = Event()
advance_release = Event()
settle_fixture = bool(os.getenv("HIVE_FIXTURE_SETTLE"))
settled = False
snoozed = False
archived_woken = False
deck_extra = False
snoozed_ids = set()
fail_next_snooze = False
delay_unanchored = False
triage_writes = []
working_fixture = bool(os.getenv("HIVE_FIXTURE_WORKING"))
working = True
settle_events = [dict(id=f"post-{i}", label="Codex", createdAt=now,
                      content=f"Post {i}\n\n" + content, mentionsOwner=True) for i in range(4)]

chat_fixture = bool(os.getenv("HIVE_FIXTURE_CHAT"))
desktop_fixture = bool(os.getenv("HIVE_FIXTURE_DESKTOP"))
displays_fixture = bool(os.getenv("HIVE_FIXTURE_DISPLAYS"))
if displays_fixture:
    content = "The [status board](https://status.example/wall) and the [plan](https://plan.example/) are up."
displays = [dict(id="bridge-lounge", name="Lounge TV", canPower=True, canEdit=False, state="offline", detail="Off", showing=None),
            dict(id="kitchen", name="Kitchen tablet", canPower=False, canEdit=True, state="ready", detail="Ready", showing=None)]
chat_owner = f"{20:064x}"
chat_events = [dict(id=f"chat-{i}", pubkey=f"{20+i:064x}", label=label, createdAt=now, content=text, mentionsOwner=i != 0)
               for i, (label, text) in enumerate([
    ("Owner", "Can we distinguish the sample agents by colour?"),
    ("Agent A", "Yes. Each agent keeps an identity colour.\n\n| Agent | Hue | Tiles |\n|:---|---:|:---:|\n| Agent B | 135 | yes |\n| Agent D | 90 | yes |\n\n- Owner posts stay neutral\n- Compare the client palettes"),
    ("Agent B", "The tiles show each agent's colour."),
    ("Agent C", "The clients can use the same palette."),
    ("Agent D", "The owner has a separate style.")])]
if chat_fixture:
    thread = dict(thread, title="Agent bubble colours", lastId="chat-4", count=len(chat_events), reportKind="question")

quick_root, quick_ask, open_question, multi_root, multi_ask = "d" * 64, "e" * 64, "f" * 64, "8" * 64, "9" * 64
quick_owner = "f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9"
quick_thread = dict(thread, rootId=quick_root, channelId="channel-1", channelName="channel-01",
                    rootSnippet="Quick reply fixture", lastId=quick_ask, count=2)
quick_events = [
    dict(id=open_question, pubkey=f"{1:064x}", label="Other Agent 01", createdAt=now,
         content="Which build?\nStatus: question", mentionsOwner=True),
    dict(id=quick_ask, pubkey=f"{1:064x}", label="Other Agent 01", createdAt=now,
         content="Run the checks?\nChoices: Yes / No\nStatus: question", mentionsOwner=True,
         choices=dict(questions=[dict(prompt="Run the checks?", options=["Yes", "No"], multiple=False)], answered=False)),
]
# Not in the triage list, like a thread settled long ago: only a link opens it.
linked_root = "7" * 64
linked_events = [dict(id="6" * 64, pubkey=f"{1:064x}", label="Other Agent 01", createdAt=now, mentionsOwner=False,
                      content=f"Settled long ago.\n\n[Related thread](https://x.net.au/hive/thread/{quick_root})")]
# Its own thread, so every option fits above the iPhone action panel without scrolling.
multi_thread = dict(thread, rootId=multi_root, channelId="channel-1", channelName="channel-01",
                    rootSnippet="Multiple choice fixture", lastId=multi_ask, count=1)
multi_events = [dict(id=multi_ask, pubkey=f"{1:064x}", label="Other Agent 01", createdAt=now, mentionsOwner=True,
                     content="Two quick ones.\n\n**Which build?**\nChoices: Beta / Release\n\n"
                             "Which devices?\nChoices (all that apply): iPhone / iPad / Mac\nStatus: question",
                     choices=dict(questions=[
                         dict(prompt="Which build?", options=["Beta", "Release"], multiple=False),
                         dict(prompt="Which devices?", options=["iPhone", "iPad", "Mac"], multiple=True),
                     ], answered=False))]

# Routines from chat: an agent proposes a routine for itself.
routine_fixture = bool(os.getenv("HIVE_FIXTURE_ROUTINE"))
routine_agent = "a" * 64
routine_events = [
    dict(id="routine-ask", pubkey="f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9", label="Owner", createdAt=now,
         content="@Helper check the backups every Monday at 7", mentionsOwner=False),
    dict(id="routine-card", pubkey=routine_agent, label="Helper", createdAt=now, replyTo="routine-ask", mentionsOwner=True,
         content="I can do that every Monday.\n\nRoutine: Check backups\nEvery: hive-routine v1 repeat=days tz=Australia/Melbourne at=07:00 days=MON agent=" + routine_agent +
                 "\nTask: check the backups and tell me if any failed\nApprove: create routine \"Check backups\"\nStatus: review")]
# An older client's plain Approved (no receipt) must not show "Routine created".
if os.getenv("HIVE_FIXTURE_ROUTINE_PLAIN"):
    routine_events.append(dict(id="routine-plain", pubkey="f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9",
                               label="Owner", createdAt=now, replyTo="routine-card", mentionsOwner=False,
                               content='@Helper Approved: create routine "Check backups"'))
if routine_fixture:
    thread = dict(thread, title="Backups routine", lastId=routine_events[-1]["id"], count=len(routine_events), reportKind="question")

class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        global settled, archived_woken, snoozed, fail_next_snooze
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))))
        if displays_fixture and self.path.startswith("/api/displays/"):
            _, _, _, wanted, action = self.path.split("/")
            display = next(d for d in displays if d["id"] == wanted)
            status, data = 200, dict(ok=True)
            if body.get("url") == "https://refused.example":
                status, data = 409, dict(error=display["name"] + " isn't connected.")
            elif action == "show":
                title = urlparse(body["url"]).hostname
                display.update(state="unconfirmed", detail=f"Unconfirmed: {title} was sent, but can't report back", showing=dict(kind="link", title=title, since=now))
            else:
                display.update(state="offline" if action == "off" else "ready", detail="Off" if action == "off" else "Ready", showing=None)
            self.send_response(status); self.send_header("Content-Type", "application/json"); self.end_headers(); self.wfile.write(json.dumps(data).encode()); return
        if tools_fixture and self.path == "/api/auth/device":
            data = dict(userCode="TESTCODE", deviceCode="fixture-device", expiresAt=now) if body.get("action") == "start" else (dict(status="pending") if os.getenv("HIVE_FIXTURE_PAIRING_PENDING") else dict(status="approved", token="public-tools-fixture-token", scope="triage", label="Fixture device"))
            self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers(); self.wfile.write(json.dumps(data).encode()); return
        if settle_fixture and self.path == "/api/triage":
            triage_writes.append(body)
        if settle_fixture and self.path == "/api/triage" and body.get("action") == "wake":
            ids = body.get("rootIds") or []
            for item in ids:
                snoozed_ids.discard(item)
            if "root" in ids:
                settled = False
                snoozed = False
            if "root-b" in ids:
                archived_woken = True
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b"{}")
            return
        if settle_fixture and self.path == "/api/triage" and body.get("action") == "snooze":
            ids = body.get("rootIds") or []
            if fail_next_snooze:
                fail_next_snooze = False
                err = json.dumps(dict(error="Snooze failed")).encode()
                self.send_response(500)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(err)))
                self.end_headers()
                self.wfile.write(err)
                return
            if any(item in ("root", "root-2") for item in ids):
                snoozed_ids.update(ids)
                if "root" in ids:
                    snoozed = True
                    settled = False
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(b"{}")
                return
        if settle_fixture and self.path == "/api/triage" and body.get("action") == "undo":
            ids = body.get("rootIds") or []
            if ids in (["root"], ["root-2"]):
                target = ids[0]
                had = (settled or snoozed) if target == "root" else (target in snoozed_ids)
                reply = {} if had else dict(refused=ids)
                snoozed_ids.discard(target)
                if target == "root":
                    settled = False
                    snoozed = False
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(json.dumps(reply).encode())
                return
        if not settle_fixture or self.path != "/api/triage" or body != dict(
                action="settle", items=[dict(rootId="root", upTo="post-3", upToAt=now)]):
            self.send_error(400, "Wrong settlement bookmark")
            return
        settled = True
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(b"{}")

    def do_GET(self):
        global advance_fixture, settled, working, archived_woken, snoozed, deck_extra, fail_next_snooze, delay_unanchored, channels, recent_moved, recent_empty, recent_closed, recent_plain
        if tools_fixture and self.path == "/api/setup/status":
            data = dict(mode="normal", claimed=True, ownerSource="config", installPubkey=None,
                        owner="f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9",
                        release="fixture", version=dict(version="1", commit="fixture"),
                        capabilities=dict(bootstrap=["setup-status-v1", "owner-nip98-v1", "device-pairing-v1", "hosted-proxy-v1"],
                                          hosted=dict(available=True, capabilities=["agent-create-request-id-v1", "provider-create-only-v1"], providerKinds=["openai-compatible"])))
            self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers(); self.wfile.write(json.dumps(data).encode()); return
        if tools_fixture and self.path.startswith("/api/auth/device"):
            data = dict(paired=self.headers.get("Authorization") == "Device public-tools-fixture-token", scope="triage", label="Fixture device")
            self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers(); self.wfile.write(json.dumps(data).encode()); return
        if tools_fixture and self.path.startswith("/api/channels/") and self.path.endswith("/canvas"):
            data = dict(content="Shared decision context\n\nThis is a synthetic canvas preview.", updatedAt=now)
            self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers(); self.wfile.write(json.dumps(data).encode()); return
        if self.path.startswith("/api/reactions?"):
            items = [dict(eventId="long-post", pubkey="a" * 64, emoji="👍"),
                     dict(eventId="long-post", pubkey="a" * 64, emoji="👍"),
                     dict(eventId="long-post", pubkey="b" * 64, emoji="👍"),
                     dict(eventId="long-post", pubkey="b" * 64, emoji="💬"),
                     dict(eventId="another-post", pubkey="b" * 64, emoji="❤️")] if tools_fixture else []
            self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers(); self.wfile.write(json.dumps(dict(items=items, truncated=False)).encode()); return
        if self.path.startswith("/shared-link"):
            body = b"<html><head><meta name='viewport' content='width=device-width'><title>Shared fixture link</title></head><body><h1>Shared fixture link</h1><p>Public synthetic share test.</p><a href='http://127.0.0.1:18762/shared-link-target'>Share this link</a></body></html>"
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers(); self.wfile.write(body); return
        if self.path.startswith("/test/activity") and recent_fixture:
            # New activity in ?channel=; without one, back to the start. ?empty= has an agent working and no threads.
            # ?closed= settles a thread; ?plain= is one nobody has replied to yet.
            query = parse_qs(urlparse(self.path).query)
            moved = (query.get("channel") or [None])[0]
            recent_empty = (query.get("empty") or [None])[0]
            recent_closed = (query.get("closed") or [None])[0]
            recent_plain = (query.get("plain") or [None])[0]
            channels = [dict(c, lastAt=ago(0)) if c["channelId"] == moved else c for c in recent_order]
            recent_moved += 1
            data = {}
        elif self.path.startswith("/test/working/") and working_fixture:
            working = self.path.endswith("/on")
            data = {}
        elif self.path.startswith("/api/changes"):
            moment = datetime.now(timezone.utc)
            state = "1" if working_fixture and working else "0"
            busy = [("channel-0", "root")] if state == "1" else [("zulu", "old-root"), ("bravo", "bravo-1")] if recent_fixture else []
            data = dict(cursor=state * 64, dataCursor=f"{recent_moved:064x}",
                        working=dict(generatedAt=moment.isoformat(), entries=[dict(channelId=c, rootId=r, pubkey="0" * 64, expiresAt=(moment + timedelta(hours=1)).isoformat()) for c, r in busy]))
            import time
            time.sleep(1)
        elif self.path.startswith("/api/search"):
            q = (parse_qs(urlparse(self.path).query).get("q") or [""])[0]
            if q == "failquery":
                self.send_error(500, "Search backend failed")
                return
            def hit(event, root, channel, minutes, snippet=None):
                at = (datetime.now(timezone.utc) - timedelta(minutes=minutes)).isoformat()
                return dict(eventId=event, rootId=root, channelId=channel, channelName=channel,
                            label="Fixture", createdAt=at, snippet=snippet or ("quota " + event))
            if q == "anchored":
                data = dict(items=[hit("old-10", "root", "channel-00", 300, "…anchored hit in old window…")])
            else:
                data = dict(items=[hit("search-new", "root-b", "buzz-ui", 5), hit("search-mid", "root-a", "general", 60),
                                   hit("search-old-same-thread", "root-b", "buzz-ui", 120), hit("search-old", "root-c", "general", 600)])
        elif self.path == "/api/working-agents":
            moment = datetime.now(timezone.utc)
            data = dict(generatedAt=moment.isoformat(), entries=[dict(channelId="channel-0", rootId="root", pubkey="0" * 64, expiresAt=(moment + timedelta(hours=1)).isoformat())] if working_fixture and working else [])
        elif self.path.startswith("/api/triage/media") and image_fixture:
            query = parse_qs(urlparse(self.path).query)
            path = images.get((query.get("url") or [""])[0])
            if query.get("root") != ["root"] or path is None:
                self.send_error(404); return
            if query.get("thumb") == ["1"]:
                self.send_error(404, "Older upload has no thumbnail"); return
            image = path.read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", str(len(image)))
            self.end_headers(); self.wfile.write(image); return
        elif self.path == "/test/drive-ranges" and image_fixture:
            data = dict(ranges=drive_ranges)
        elif self.path.startswith("/api/triage/drive/stream/ticket") and image_fixture:
            video = Path(__file__).with_name("video-fixture.mp4").read_bytes()
            asked = self.headers.get("Range")
            drive_ranges.append(asked or "all")
            first, last = 0, len(video) - 1
            if asked:
                start, end = asked.removeprefix("bytes=").split("-")
                first = int(start); last = min(int(end), last) if end else last
            part = video[first:last + 1]
            self.send_response(206 if asked else 200)
            self.send_header("Content-Type", "video/mp4")
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Length", str(len(part)))
            if asked: self.send_header("Content-Range", f"bytes {first}-{last}/{len(video)}")
            self.end_headers(); self.wfile.write(part); return
        elif self.path.startswith("/api/triage/drive") and image_fixture:
            query = parse_qs(urlparse(self.path).query)
            if query.get("root") != ["root"] or query.get("url") != [drive_url]:
                self.send_error(404); return
            if "/poster" in self.path:
                image = Path(__file__).with_name("screenshot-fixture.png").read_bytes()
                self.send_response(200)
                self.send_header("Content-Type", "image/png")
                self.send_header("Content-Length", str(len(image)))
                self.end_headers(); self.wfile.write(image); return
            data = dict(name="Promo (30s).mp4", mimeType="video/mp4", size=1, stream="/api/triage/drive/stream/ticket")
        elif self.path == "/test/advance-waiting" and settle_fixture:
            data = dict(waiting=advance_waiting.wait(3))
        elif self.path == "/test/advance-release" and settle_fixture:
            advance_release.set()
            data = {}
        elif self.path.startswith("/test/reset") and settle_fixture:
            query = parse_qs(urlparse(self.path).query)
            settled = False
            snoozed = False
            archived_woken = False
            deck_extra = False
            snoozed_ids.clear()
            fail_next_snooze = False
            advance_fixture = query.get("advance") == ["1"]
            advance_waiting.clear()
            advance_release.clear()
            delay_unanchored = query.get("delay") == ["1"]
            triage_writes.clear()
            data = {}
        elif self.path.startswith("/test/deck-setup") and settle_fixture:
            query = parse_qs(urlparse(self.path).query)
            settled = False
            snoozed = False
            archived_woken = False
            snoozed_ids.clear()
            triage_writes.clear()
            deck_extra = query.get("extra") == ["1"]
            fail_next_snooze = query.get("fail_next_snooze") == ["1"]
            data = dict(extra=deck_extra, fail_next_snooze=fail_next_snooze)
        elif self.path == "/test/writes" and settle_fixture:
            data = dict(writes=triage_writes)
        elif self.path == "/api/chat/config":
            data = dict(ownerPubkey="f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9",
                        nip98EventsUrl="http://127.0.0.1:18762/events", relayUrl="ws://127.0.0.1:18762",
                        mediaHost="relay.example" if image_fixture else "http://127.0.0.1:18762",
                        usageConfigured=not bool(os.getenv("HIVE_FIXTURE_NO_TELEMETRY")))
        elif self.path == "/api/agents":
            data = dict(agents=[dict(pubkey="0" * 64, displayName="Fixture Agent", archived=False)])
        elif self.path.startswith("/api/channels/") and self.path.endswith("/members"):
            # Many tiles, like a real project: the TV side column must not
            # push the reader below the screen.
            data = dict(members=[dict(pubkey="0" * 64, role="member", label="Fixture Agent")] +
                        [dict(pubkey=f"{i:064x}", role="bot", label=f"Other Agent {i:02}") for i in range(1, 15)])
        elif self.path.startswith("/api/auth/device"):
            data = dict(paired=True, scope="triage") if settle_fixture else dict(paired=False)
        elif self.path.startswith("/api/triage/thread"):
            tquery = parse_qs(urlparse(self.path).query)
            focus = (tquery.get("focus") or [None])[0]
            if settle_fixture and focus == "old-10":
                old_events = [dict(id=f"old-{i}", label="Codex", createdAt=now,
                                   content=f"Old {i}\n\n" + content, mentionsOwner=False) for i in range(12)]
                data = dict(events=old_events, total=501, truncated=True, anchored=True)
            elif settle_fixture:
                if delay_unanchored:
                    import time
                    time.sleep(0.6)
                events = [dict(e, content="Short post") for e in settle_events] if advance_fixture else settle_events
                data = dict(events=events, total=4, truncated=False, anchored=False)
            elif routine_fixture:
                plain_approved = bool(os.getenv("HIVE_FIXTURE_ROUTINE_PLAIN"))
                routine_items = [
                    dict(kind="message", eventId="routine-ask"),
                    dict(kind="card", card=dict(
                        agent="Helper",
                        replyIds=["routine-card"],
                        state="review",
                        approval=dict(
                            action='create routine "Check backups"',
                            decision="approved" if plain_approved else None,
                            superseded=False,
                            routine=dict(
                                name="Check backups",
                                schedule=dict(repeat="days", hour=7, minute=0, days=[1], everyHours=6, timeZone="Australia/Melbourne"),
                                agentPubkey=routine_agent,
                                task="check the backups and tell me if any failed",
                                routineId=None,
                                problem=None,
                                created=False,
                            ),
                        ),
                    )),
                ] + [dict(kind="message", eventId=e["id"]) for e in routine_events[2:]]
                data = dict(ownerPubkey="f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9", events=routine_events, items=routine_items, total=len(routine_events), truncated=False)
            else:
                data = dict(ownerPubkey=chat_owner, events=chat_events, total=len(chat_events), truncated=False) if chat_fixture else \
                    dict(events=[dict(id="long-post", label="Codex", createdAt=now,
                                      content=content, mentionsOwner=True, images=list(images) if image_fixture else [])], total=1, truncated=False)
            if tools_fixture and parse_qs(urlparse(self.path).query).get("root") == [quick_root]:
                data = dict(ownerPubkey=quick_owner, events=quick_events, total=len(quick_events), truncated=False)
            if tools_fixture and parse_qs(urlparse(self.path).query).get("root") == [linked_root]:
                data = dict(ownerPubkey=quick_owner, events=linked_events, total=len(linked_events), truncated=False)
            if tools_fixture and parse_qs(urlparse(self.path).query).get("root") == [multi_root]:
                data = dict(ownerPubkey=quick_owner, events=multi_events, total=len(multi_events), truncated=False)
        elif self.path.startswith("/api/triage"):
            if settle_fixture:
                settle_threads = [dict(thread, lastId="post-3", count=4, status=("snoozed" if (snoozed or "root" in snoozed_ids) else "settled" if settled else "needs_you"))]
                if advance_fixture:
                    if (settled or snoozed) and not advance_waiting.is_set():
                        advance_waiting.set()
                        advance_release.wait(15)
                    for suffix, title in [("b", "Automatic next"), ("c", "My new choice")]:
                        settle_threads.append(dict(thread, rootId="root-" + suffix, title=title, rootSnippet=title,
                                                   lastSnippet=title, lastId="post-3", count=4))
                if deck_extra:
                    settle_threads.append(dict(thread, rootId="root-2", channelId="channel-1", channelName="channel-01",
                                               rootSnippet="Second deck fixture", lastSnippet="Second deck fixture",
                                               lastId="post-3", count=4, reportKind="done",
                                               status=("snoozed" if "root-2" in snoozed_ids else "needs_you")))
                if archived_woken:
                    settle_threads.append(dict(thread, rootId="root-b", channelId="channel-0", channelName="buzz-ui", rootSnippet="Archived search thread", lastId="post-3", count=4, status="needs_you"))
                needs_count = sum(1 for item in settle_threads if item["status"] == "needs_you")
                data = dict(revision=1, generatedAt=now, needsYou=needs_count,
                            counts=dict(decisions=needs_count, done=0, unclassified=0, waiting=0, seedsDue=0),
                            threads=settle_threads, channels=channels)
            else:
                data = dict(revision=1, generatedAt=now, needsYou=1,
                            counts=dict(decisions=1, done=0, unclassified=0, waiting=0, seedsDue=0),
                            threads=(cell_threads if cell_text_fixture else ([dict(t, lastLabel="You", lastSnippet=t["rootSnippet"]) if t["rootId"] == recent_plain else t
                                      for t in recent_threads if t["channelId"] != recent_empty and t["rootId"] != recent_closed] if recent_fixture else [thread])), channels=channels)
            if tools_fixture:
                data["threads"] += [quick_thread, multi_thread]
        elif self.path == "/api/agent-tiles" and not os.getenv("HIVE_FIXTURE_NO_TELEMETRY"):
            later = (datetime.now(timezone.utc) + timedelta(hours=2, minutes=10)).isoformat()
            data = dict(agents=[
                dict(pubkey="0" * 64, pool="fixture", poolTitle="Fixture pool", free=False, left=72, blocked=False, resetsAt=later, windowSeconds=18000, small=False),
                dict(pubkey=f"{1:064x}", pool="busy", poolTitle="Busy pool", free=False, left=0, blocked=True, resetsAt=later, small=False)],
                uses={"0" * 64: 3})
        elif self.path == "/api/usage" and not os.getenv("HIVE_FIXTURE_NO_TELEMETRY"):
            data = dict(refreshedAt=now, cacheSeconds=300, providers=[
                dict(id="codex", label="Codex", status="ok", scope="Account-wide quota", note="Two rolling windows", metrics=[
                    dict(label="5h window", value=20, unit="percent"),
                    dict(label="1wk window", value=100, unit="percent")]),
                dict(id="cursor-grok-bot", label="Grok", status="ok", scope="Cycle ledger", note="No weekly percentage reported", metrics=[
                    dict(label="Model-cost equivalent", value=12.34, unit="usd")]),
                dict(id="fixture-metrics", label="Example feed", status="ok", scope="", note="", metrics=[
                    dict(label="Monthly", value=28, unit="percent")])])
        elif self.path == "/api/routines":
            data = dict(routines=[
                dict(id="routine-morning", name="Morning backups", ownerPubkey="7" * 64, channelId=channels[0]["channelId"],
                     channelName=channels[0]["channelName"], text="@Fixture Agent check the backups", cron="0 20 * * *", interval=None,
                     description="hive-routine v1 repeat=daily tz=UTC at=20:00", enabled=True, editable=True, revision="a" * 64,
                     nextRunAt=now, updatedAt=now,
                     lastRun=dict(status="completed", result="noReply", startedAt=now, error=None, messageId="b" * 64, replies=0)),
                dict(id="routine-raw", name="Made elsewhere", ownerPubkey="7" * 64, channelId=None, channelName=None, text=None,
                     cron="0 9 * * 1-5", interval=None, description=None, enabled=False, editable=False, revision=None,
                     nextRunAt=None, updatedAt=None, lastRun=None)])
        elif self.path == "/api/jobs":
            data = dict(configured=True, collectedAt=now, jobs=[
                dict(id="health", name="Worker health check", host="worker", schedule="Every minute", controllable=True, enabled=True, result="failed", lastRunAt=now, nextRunAt=now, error=None),
                dict(id="stills", name="Scheduled snapshots", host="camera-host", schedule="Daily at 09:00 (UTC)", controllable=True, enabled=False, result="ok", lastRunAt=now, nextRunAt=None, error=None),
                dict(id="disk", name="Build host disk check", host="build-host", schedule="Every 5 minutes", controllable=True, enabled=None, result="unknown", lastRunAt=None, nextRunAt=None, error="Host is unavailable")])
        elif self.path == "/api/displays" and displays_fixture:
            data = dict(displays=displays, addUrl="https://hive.example/tv")
        elif self.path == "/api/desktop" and desktop_fixture:
            data = dict(enabled=True, state="agent", holder="Cursor", epoch="epoch-1", gen=4,
                        persist_ok=False, uncontained=True, egress_ok=False, frame_capture="failed",
                        resume_available=False, display=dict(instance_id="disp-a", name="Main"))
        elif self.path == "/api/desktop/frame" and desktop_fixture:
            self.send_response(502)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", "2")
            self.end_headers()
            self.wfile.write(b"{}")
            return
        elif self.path == "/api/gx10/system" and not os.getenv("HIVE_FIXTURE_NO_TELEMETRY"):
            data = dict(ok=True, stale=False, error=None, cpuPercent=42, gpuPercent=68,
                        collectedAt=datetime.now(timezone.utc).isoformat())
        else:
            self.send_error(404)
            return
        body = json.dumps(data).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

ThreadingHTTPServer(("127.0.0.1", int(os.getenv("HIVE_FIXTURE_PORT", "18761"))), Handler).serve_forever()
