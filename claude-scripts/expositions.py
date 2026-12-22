#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.12"
# dependencies = []
# ///
"""Weekly sheet of the Paris exhibitions closing within 21 days.

Once a week one French markdown sheet is rewritten whole: the exhibitions whose
last day falls in the window, at the venues listed in an editable venue file,
closing date first, plus a short capped "Ailleurs" section of other long runs in
Paris so that a venue worth following shows up. Source: the keyless Paris
open-data dataset "Que faire à Paris", one HTTP call per run.

Never buys, books or sends anything. It writes two files: the sheet and (through
the scheduler's redirection) its log. One summary line ends every run, failures
included, so the log's age is a liveness signal.

Exit contract (portfolio-wide):
  0  the sheet was written. This holds when the followed section is empty and
     when it lists closings: closings are news, not a finding.
  2  could not run, which is UNKNOWN, never "nothing closes". The previous
     sheet body stays byte for byte under a dated banner on line 1.
  1  unused: closings are news, not a finding.
Exit 2 also pushes once through the notifier (job name, exit code, cause words;
never a path or a venue); a failed push is noted on the log line, never a new
exit code.
A zero count of the unfiltered window is exit 2: a valid query on an empty
window answers 200 with [], byte-for-byte what a broken query that still parses
looks like. A window with no row tagged "Expo" is exit 2 for the same reason,
and so is a window whose Expo-tagged rows are all rejected by the exhibition test
("aucune exposition reconnue"): a changed tag or title vocabulary must not read
as a quiet week. An unparseable date_start or date_end is exit 2 as well.

Dates: the API labels local clock times "+00:00". The calendar day is
date_end[:10]; no timezone is ever converted (converting would move rows that
end at 23:59:59 to the next day).

Endpoint: `exports/json`, never `records`, which caps at 100 rows per call.

The script is mirrored publicly, so it carries no venue list and no personal
path; both come from defaults built on Path.home(), overridable by environment:
  EXPOSITIONS_API_BASE  dataset URL, without /exports/json
  EXPOSITIONS_SHEET     the sheet (default: iCloud Drive Maison/sorties.md)
  EXPOSITIONS_VENUES    the venue file, one venue per line, # comments
  EXPOSITIONS_TODAY     ISO date, for tests only
  EXPOSITIONS_TIMEOUT   HTTP timeout in seconds, lowered by tests only
  EXPOSITIONS_NOTIFIER  the notifier executable (default: scripts/notifier.sh
                        under ~/.claude), replaced by a stub in tests
Nothing personal is sent: generic User-Agent, no cookie, no key.

A LaunchAgent cannot fault an evicted ("dataless") iCloud file back in: the
read dies on EDEADLK. Before reading the venue file or the previous sheet, a
file that carries the dataless flag is downloaded with `brctl download` and
waited for; one still dataless after the wait is exit 2, never a silent empty
read. A failure line names the exception class and errno, never a path.
"""
from __future__ import annotations

import http.client
import json
import os
import re
import signal
import stat
import subprocess
import sys
import tempfile
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Mapping
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from pathlib import Path

WINDOW_DAYS = 21
MIN_RUN_DAYS = 7
ELSEWHERE_MIN_RUN_DAYS = 21
ELSEWHERE_CAP = 5

EXCLUDED_TAGS = frozenset({"Atelier", "Conférence", "Nuit"})

# Compiled against folded titles (no accents, lower case, hyphens as spaces).
# Not a bare "atelier": the studio-museums run shows titled "Dans l'atelier de...",
# and workshops already carry the Atelier tag.
TITLE_EXCLUSIONS: tuple[re.Pattern, ...] = (
    re.compile(r"\bvisites? guidees?\b"),
    re.compile(r"\bateliers? en famille\b"),
    re.compile(r"\bconferences?\b"),
    re.compile(r"\bprojections?\b"),
    re.compile(r"\bbook ?club\b"),
)

SELECTED_FIELDS = ("id", "title", "address_name", "address_zipcode",
                   "date_start", "date_end", "qfap_tags", "url")
NON_NULL_FIELDS = ("title", "url", "address_name", "date_start", "date_end")


class SourceUnknown(Exception):
    """The source cannot be trusted; the message is the French reason."""

    def __init__(self, reason: str, tag: str = ""):
        super().__init__(reason)
        self.reason = reason
        self.tag = tag  # exception class and errno only, safe for a public log


class VenueFileError(Exception):
    """The venue file holds no active line."""


@dataclass(frozen=True)
class Show:
    end: date
    title: str
    venue: str
    url: str


@dataclass(frozen=True)
class Selection:
    followed: list[Show]
    elsewhere: list[Show]
    elsewhere_total: int
    window_total: int
    expo_total: int
    skipped: int


def _strip_marks(s: str) -> str:
    """Drops combining marks and invisible format characters (BOM, zero-width space)."""
    return "".join(c for c in unicodedata.normalize("NFKD", s)
                   if not unicodedata.combining(c) and unicodedata.category(c) != "Cf")


def fold(s: str) -> str:
    """Accents stripped, casefolded, curly apostrophe and hyphens read plainly,
    whitespace collapsed. Idempotent."""
    s = _strip_marks(s).casefold()
    s = _strip_marks(s).casefold()
    s = s.replace("’", "'")
    for dash in ("-", "‐", "–"):
        s = s.replace(dash, " ")
    return " ".join(s.split())


def parse_venues(text: str) -> list[str]:
    venues = []
    for line in text.splitlines():
        folded = fold(line.split("#", 1)[0])
        if folded:
            venues.append(folded)
    if not venues:
        raise VenueFileError("no active venue line")
    return venues


def match_venue(address_name: str | None, venues: list[str]) -> bool:
    if not address_name:
        return False
    folded = fold(address_name)
    return any(v in folded for v in venues)


def day(iso: str) -> date:
    """The calendar day of an API timestamp. The "+00:00" label is false (local
    clock time), so the date part is taken as is and no timezone is converted."""
    return date.fromisoformat(iso[:10])


def in_window(end: date, today: date, days: int = WINDOW_DAYS) -> bool:
    return today <= end <= today + timedelta(days=days)


def is_exhibition(rec: dict) -> bool:
    tags_raw = rec.get("qfap_tags")
    if not tags_raw or rec.get("date_start") is None or rec.get("date_end") is None:
        return False
    tags = {t.strip() for t in tags_raw.split(";")}
    if "Expo" not in tags or tags & EXCLUDED_TAGS:
        return False
    title = fold(rec.get("title") or "")
    if any(p.search(title) for p in TITLE_EXCLUSIONS):
        return False
    run = (day(rec["date_end"]) - day(rec["date_start"])).days  # ValueError: select() reports it
    return run >= MIN_RUN_DAYS


def select(rows: list[dict], venues: list[str], today: date) -> Selection:
    seen: set[str] = set()
    followed: list[Show] = []
    elsewhere: list[Show] = []
    window_total = expo_total = skipped = 0
    any_expo_tag = False
    for rec in rows:
        if not isinstance(rec, dict):
            raise SourceUnknown("réponse illisible")
        for key in SELECTED_FIELDS:
            if key not in rec:
                raise SourceUnknown(f"champ manquant : {key}")
        if rec["id"] is not None:
            if rec["id"] in seen:
                continue
            seen.add(rec["id"])
        if rec["date_end"] is None:
            skipped += 1
            continue
        try:
            end = day(rec["date_end"])
        except ValueError:
            raise SourceUnknown("champ illisible : date_end") from None
        if not in_window(end, today):
            continue
        window_total += 1
        if "Expo" in {t.strip() for t in (rec["qfap_tags"] or "").split(";")}:
            any_expo_tag = True
        if any(rec[k] is None for k in NON_NULL_FIELDS):
            skipped += 1
            continue
        try:
            exhibition = is_exhibition(rec)
        except ValueError:
            raise SourceUnknown("champ illisible : date_start") from None
        if not exhibition:
            continue
        expo_total += 1
        show = Show(end, rec["title"], rec["address_name"], rec["url"])
        if match_venue(rec["address_name"], venues):
            followed.append(show)
        elif (str(rec["address_zipcode"] or "").startswith("75")
              and (end - day(rec["date_start"])).days >= ELSEWHERE_MIN_RUN_DAYS):
            elsewhere.append(show)
    if window_total == 0:
        raise SourceUnknown("aucun événement dans la fenêtre")
    if not any_expo_tag:
        raise SourceUnknown("aucune exposition étiquetée")
    if expo_total == 0:
        raise SourceUnknown("aucune exposition reconnue")
    key = lambda s: (s.end, s.venue, s.title)  # noqa: E731
    followed.sort(key=key)
    elsewhere.sort(key=key)
    return Selection(followed, elsewhere[:ELSEWHERE_CAP], len(elsewhere),
                     window_total, expo_total, skipped)


# ---------------------------------------------------------------- rendering

# French dates come from these tables, never from locale: a LaunchAgent has no LANG.
JOURS = ("lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche")
JOURS_COURTS = ("lun.", "mar.", "mer.", "jeu.", "ven.", "sam.", "dim.")
MOIS = ("janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août",
        "septembre", "octobre", "novembre", "décembre")
MOIS_COURTS = ("janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août",
               "sept.", "oct.", "nov.", "déc.")

LISTE_LIEUX_FOOTER = ("Lieux suivis : `sorties-lieux.txt`, dans ce dossier. Une ligne par lieu ; "
                      "un lieu absent n'apparaît qu'ici, dans « Ailleurs ».")


def _jour(d: date) -> str:
    return "1er" if d.day == 1 else str(d.day)


def fr_short(d: date) -> str:
    return f"{JOURS_COURTS[d.weekday()]} {_jour(d)} {MOIS_COURTS[d.month - 1]}"


def fr_long(d: date, today: date) -> str:
    text = f"{JOURS[d.weekday()]} {_jour(d)} {MOIS[d.month - 1]}"
    return text if d.year == today.year else f"{text} {d.year}"


def _fr_full(d: date) -> str:
    return f"{JOURS[d.weekday()]} {_jour(d)} {MOIS[d.month - 1]} {d.year}"


def _count(n: int) -> str:
    return f"{n:,}".replace(",", " ")


def _lus(n: int) -> str:
    return f"{_count(n)} événement lu" if n == 1 else f"{_count(n)} événements lus"


def clean_text(s: str) -> str:
    """Untrusted text into one markdown line: whitespace collapsed, metacharacters escaped."""
    escaped = re.sub(r"([\\`*_\[\]<>|])", r"\\\1", " ".join(s.split()))
    return re.sub(r"(?i)www\.", r"www\\.", escaped.replace("://", "\\://"))


def _linkable(url: str) -> bool:
    """Only an https URL with no whitespace, control or angle-bracket character is linked."""
    return url.startswith("https://") and not any(
        (c.isspace() or c in "<>" or unicodedata.category(c) in ("Cc", "Cf")) for c in url)


def _row(show: Show) -> str:
    line = f"- **{fr_short(show.end)}** · {clean_text(show.title)} · {clean_text(show.venue)}"
    if _linkable(show.url):
        url = show.url.replace("(", "%28").replace(")", "%29")
        line += f" · [fiche]({url})"
    return line


def render(sel: Selection, today: date, run_at: datetime) -> str:
    until = fr_long(today + timedelta(days=WINDOW_DAYS), today)
    n = len(sel.followed)
    status = (f"> Relevé du {_fr_full(today)} à {run_at:%H:%M} : "
              f"{n} exposition{'s' if n > 1 else ''} à vos lieux, "
              f"{_count(sel.elsewhere_total)} ailleurs dans Paris, "
              f"sur {_lus(sel.window_total)} (Que faire à Paris).")
    out = [status, "", f"# Expositions qui ferment d'ici le {until}", "", "## À vos lieux", ""]
    if sel.followed:
        out += [_row(s) for s in sel.followed]
    else:
        out.append(f"Aucune exposition ne ferme à vos lieux d'ici le {until} "
                   f"({_lus(sel.window_total)}).")
    if sel.elsewhere_total:
        out += ["", f"## Ailleurs à Paris ({len(sel.elsewhere)} sur {_count(sel.elsewhere_total)})", ""]
        out += [_row(s) for s in sel.elsewhere]
    out += ["", LISTE_LIEUX_FOOTER]
    return "\n".join(out) + "\n"


def banner_failed(run_at: datetime, reason_fr: str) -> str:
    return (f"> Passage du {_fr_full(run_at.date())} à {run_at:%H:%M} non abouti : {reason_fr}. "
            "La liste ci-dessous date d'un relevé précédent ; "
            "ne la lisez pas comme celle de la semaine.")


def mark_failed(previous: str | None, run_at: datetime, reason_fr: str) -> str:
    """Line 1 becomes the failure banner; every later byte is kept. A first line
    that is not a status line ("> ") is a hand edit: the banner is prepended."""
    banner = banner_failed(run_at, reason_fr)
    if not previous:
        return banner + "\n"
    first, sep, rest = previous.partition("\n")
    if first.startswith("> "):
        return banner + (sep or "\n") + rest
    return banner + "\n" + previous


# ---------------------------------------------------------------- fetch, write, main

DEFAULT_API_BASE = "https://opendata.paris.fr/api/explore/v2.1/catalog/datasets/que-faire-a-paris-"
DEFAULT_MAISON = Path("Library/Mobile Documents/com~apple~CloudDocs/Maison")
DEFAULT_TIMEOUT = 30.0
DEFAULT_NOTIFIER = Path(".claude/scripts/notifier.sh")
USER_AGENT = "opendata-probe/1.0"


def build_url(base: str, today: date) -> str:
    """exports/json over a deliberate superset of the window (the server's
    timezone for a literal date is unverified); select() trims it exactly."""
    where = (f'date_end >= "{today - timedelta(days=1)}" '
             f'and date_end < "{today + timedelta(days=WINDOW_DAYS + 2)}"')
    query = urllib.parse.urlencode({"where": where, "select": ",".join(SELECTED_FIELDS)},
                                   quote_via=urllib.parse.quote)
    return f"{base.rstrip('/')}/exports/json?{query}"


def fetch(url: str, timeout: float = DEFAULT_TIMEOUT) -> list[dict]:
    request = urllib.request.Request(
        url, headers={"User-Agent": USER_AGENT, "Accept": "application/json"})
    for attempt in (1, 2):
        try:
            with urllib.request.urlopen(request, timeout=timeout) as response:
                status, body = response.status, response.read()
            break
        except urllib.error.HTTPError as e:
            e.close()
            if e.code >= 500 and attempt == 1:
                continue
            raise SourceUnknown(f"réponse HTTP {e.code}") from None
        except (OSError, http.client.HTTPException) as e:
            if attempt == 1:
                continue
            cause = getattr(e, "reason", e)
            slow = isinstance(cause, TimeoutError)
            raise SourceUnknown("source injoignable" + (" (délai dépassé)" if slow else "")) from None
    if status != 200:
        raise SourceUnknown(f"réponse HTTP {status}")
    try:
        rows = json.loads(body)
    except ValueError:
        raise SourceUnknown("réponse illisible") from None
    if not isinstance(rows, list):
        raise SourceUnknown("réponse illisible")
    return rows


def write_atomic(path: Path, text: str) -> None:
    """Temp file in the same folder, then os.replace: a reader sees the old sheet or the new one."""
    try:
        mode = stat.S_IMODE(path.stat().st_mode)
    except FileNotFoundError:
        mode = 0o644
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".sorties-", suffix=".tmp")
    try:
        os.fchmod(fd, mode)
        with os.fdopen(fd, "wb") as handle:
            handle.write(text.encode("utf-8"))
        os.replace(tmp, path)
    except BaseException:
        Path(tmp).unlink(missing_ok=True)
        raise


def _one_line(text: str) -> str:
    return " ".join(str(text).split())


# Seams for the tests: the stat call, the iCloud download request and the sleep
# are looked up at call time, so a test replaces them without touching the disk.
STAT = os.stat


def BRCTL(path: Path) -> None:  # noqa: N802 - a replaceable seam, named like a constant
    """Asks iCloud to download `path`. Never raises: the caller checks the flag."""
    try:
        subprocess.run(["/usr/bin/brctl", "download", str(path)],
                       capture_output=True, timeout=30, check=False)
    except (OSError, subprocess.SubprocessError):
        pass


SLEEP = time.sleep

SF_DATALESS = 0x40000000  # BSD st_flags bit: content evicted, only a placeholder is local
MATERIALISE_POLLS = 60
MATERIALISE_POLL_SECONDS = 1.0
NOT_DOWNLOADED = "fichier iCloud non téléchargé"


def _dataless(path: Path) -> bool:
    return bool(getattr(STAT(path), "st_flags", 0) & SF_DATALESS)


def _ensure_local(path: Path) -> None:
    """Returns once `path` holds its content. A dataless file is requested from
    iCloud and polled for a bounded time; still dataless is SourceUnknown.
    A stat error is the caller's OSError to classify."""
    if not _dataless(path):
        return
    BRCTL(path)
    for _ in range(MATERIALISE_POLLS):
        if not _dataless(path):
            return
        SLEEP(MATERIALISE_POLL_SECONDS)
    if _dataless(path):
        raise SourceUnknown(NOT_DOWNLOADED)


def _os_tag(e: OSError) -> str:
    return f"{type(e).__name__} errno {e.errno}" if e.errno is not None else type(e).__name__


def _read_venues(path: Path) -> list[str]:
    try:
        _ensure_local(path)
        return parse_venues(path.read_text(encoding="utf-8-sig"))
    except SourceUnknown:
        raise
    except OSError as e:
        raise SourceUnknown("liste des lieux illisible", _os_tag(e)) from None
    except (UnicodeDecodeError, VenueFileError):
        raise SourceUnknown("liste des lieux illisible") from None


def _run(env: Mapping[str, str], sheet: Path, venues_path: Path, run_at: datetime) -> str:
    today = date.fromisoformat(env["EXPOSITIONS_TODAY"]) if env.get("EXPOSITIONS_TODAY") else run_at.date()
    timeout = float(env.get("EXPOSITIONS_TIMEOUT") or DEFAULT_TIMEOUT)
    base = env.get("EXPOSITIONS_API_BASE") or DEFAULT_API_BASE
    venues = _read_venues(venues_path)
    sel = select(fetch(build_url(base, today), timeout), venues, today)
    try:
        write_atomic(sheet, render(sel, today, run_at))
    except OSError:
        raise SourceUnknown("écriture de la feuille impossible") from None
    return (f"fenetre={sel.window_total} expo={sel.expo_total} suivis={len(sel.followed)} "
            f"ailleurs={sel.elsewhere_total} ignores={sel.skipped}")


def _record_failure(sheet: Path, run_at: datetime, reason: str) -> str:
    """Replace line 1 of the sheet with the banner. Returns a log note when the
    sheet could not be touched; never raises."""
    try:
        try:
            _ensure_local(sheet)
            previous = sheet.read_bytes().decode("utf-8")
        except FileNotFoundError:
            previous = None
        except SourceUnknown as e:
            return f"; feuille précédente illisible, rien écrit ({e.reason})"
        except OSError as e:
            return f"; feuille précédente illisible, rien écrit ({_os_tag(e)})"
        except UnicodeDecodeError:
            return "; feuille précédente illisible, rien écrit"
        write_atomic(sheet, mark_failed(previous, run_at, reason))
    except Exception as e:  # noqa: BLE001 - the failure line must still be logged
        return f"; feuille non modifiée ({type(e).__name__})"
    return ""


# notifier.sh's own worst case is about 10 minutes: ~20 spooled messages x 20 s,
# 4 attempts x 20 s, 85 s of retry sleeps. Its first step reads secrets.json on
# the Google Drive mount with no time limit, so a hung File Provider would block
# it (and this job, which launchd then counts as running) forever. The cap sits
# above that worst case, so it never cuts a notifier that is merely retrying.
NOTIFY_TIMEOUT = 900


def notify_failure(env: Mapping[str, str], reason: str, tag: str,
                   timeout: float = NOTIFY_TIMEOUT) -> str:
    """Pushes "expositions: exit 2" with the cause words. Returns a log note
    ("" when sent); never raises. Callers pass only reason and tag, which carry
    no path and no venue."""
    try:
        notifier = Path(env.get("EXPOSITIONS_NOTIFIER") or Path.home() / DEFAULT_NOTIFIER).expanduser()
        body = f"expositions exit 2: {reason}" + (f" ({tag})" if tag else "")
        fd, tmp = tempfile.mkstemp(prefix=".expositions-push-", suffix=".txt")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                handle.write(body + "\n")
            proc = subprocess.Popen([str(notifier), "expositions: exit 2", tmp],
                                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                    start_new_session=True)
            try:
                code = proc.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except OSError:
                    pass
                proc.wait()
                return "; notification impossible (délai)"
        finally:
            Path(tmp).unlink(missing_ok=True)
    except (OSError, subprocess.SubprocessError) as e:
        return f"; notification impossible ({type(e).__name__})"
    return "" if code == 0 else f"; notification échouée (code {code})"


def main(argv: list[str] | None = None, env: Mapping[str, str] = os.environ) -> int:
    run_at = datetime.now().astimezone().replace(microsecond=0)
    stamp = run_at.isoformat()
    sheet: Path | None = None
    try:
        home = Path.home()
        sheet = Path(env.get("EXPOSITIONS_SHEET") or home / DEFAULT_MAISON / "sorties.md").expanduser()
        venues_path = Path(
            env.get("EXPOSITIONS_VENUES") or home / DEFAULT_MAISON / "sorties-lieux.txt").expanduser()
        summary = _run(env, sheet, venues_path, run_at)
    except SourceUnknown as e:
        reason, tag = e.reason, e.tag
        detail = reason + (f" ({tag})" if tag else "")
    except Exception as e:  # noqa: BLE001 - an unhandled exception would exit 1, which is unused
        reason, tag = "erreur inattendue", type(e).__name__
        detail = f"erreur inattendue ({tag}: {_one_line(e)})"
    else:
        print(f"{stamp} expositions ok: {summary} exit 0")
        return 0
    note = _record_failure(sheet, run_at, reason) if sheet is not None else "; feuille non modifiée (chemin illisible)"
    pushed = notify_failure(env, reason, tag)
    print(f"{stamp} expositions FAILED: {detail}{note}{pushed} exit 2", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
