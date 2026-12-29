#!/usr/bin/env -S uv run --script
# vigie: notifie-sa-sortie-1 (its exit 1 has already put a task on the owner's list; vigie keeps it out of the band)
# /// script
# requires-python = ">=3.12"
# dependencies = []
# ///
"""Turns the open alerts of the public my-trading-app repository into tasks, and closes them.

One GitHub issue filed by the repository's own bot, one task file. The task is closed
when its issue is, or when it was deleted. A task its owner closed himself is never
opened again; an issue that closed and opened again is a new task, `...-<number>-2.json`.

It reads GitHub without any key (the repository is public) and writes only files named
`midas-alerte-<issue number>.json`. Nothing an issue says is copied: anyone may comment
there, so each task's text is one of the sentences below.

Twice a day through launchd (`com.example.midas-alertes.plist`).
Exit 0: no alert is open. 1: at least one is. 2: could not look, or not at all of them,
which is not "no alert".
"""

from __future__ import annotations

import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
from collections.abc import Callable
from pathlib import Path

TASKS = Path.home() / ".claude" / "state" / "tasks"
API = "https://api.github.com/repos/{github-username}/my-trading-app/issues"
PAGE = "https://github.com/{github-username}/my-trading-app/issues"
BOT = "github-actions[bot]"

#: How a title begins -> what the task says. The first that fits. A `season 2: ` alert not
#: listed here is still an alert, so the last line catches it.
SENTENCES = (
    ("season 2: the prices of a day", "les prix d'un jour ne sont pas arrivés. Sans eux, aucune séance n'est possible."),
    ("season 2: a session did not take place", "une séance n'a pas eu lieu. La cause est dans l'alerte."),
    ("season 2: a character has been absent", "un personnage est absent depuis deux séances. Son modèle est peut-être à remplacer."),
    ("season 2: a session was published without", "une séance a été publiée sans aucun texte des personnages."),
    ("season 2: nobody could check", "la surveillance des séances est en panne : une séance manquée ne se verrait plus."),
    ("session-integrity: the ledger failed", "le registre publié ne tombe plus juste, ou n'a pas pu être vérifié."),
    ("session-integrity: commit", "une publication a été refusée par le contrôle : quelque chose de déjà publié a peut-être changé."),
    ("session-integrity was not dispatched", "une publication n'a pas été contrôlée. À lancer à la main."),
    ("season 2: ", "une alerte de la saison 2 attend une décision."),
)

Get = Callable[[str], object]


def get(url: str) -> object:
    request = urllib.request.Request(url, headers={
        "Accept": "application/vnd.github+json", "User-Agent": "alert-reader"})
    with urllib.request.urlopen(request, timeout=30) as answer:
        return json.load(answer)


def sentence(title: str) -> str | None:
    return next((text for start, text in SENTENCES if title.startswith(start)), None)


def open_alerts(fetch: Get) -> dict[int, str]:
    """Issue number -> what its task says."""
    found, page = {}, 1
    while True:
        some = fetch(f"{API}?state=open&per_page=100&page={page}")
        if not isinstance(some, list):
            raise ValueError("GitHub's answer is not a list of issues")
        for issue in some:
            if issue["user"]["login"] == BOT and "pull_request" not in issue and (text := sentence(issue["title"])):
                found[int(issue["number"])] = text
        if len(some) < 100:
            return found
        page += 1


def write(path: Path, task: dict) -> None:
    """Whole or not at all, and never under a name another reader would take for a task."""
    draft = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    try:
        draft.write_text(json.dumps(task, ensure_ascii=False, indent=2, sort_keys=True) + "\n", "utf-8")
        draft.replace(path)
    finally:
        draft.unlink(missing_ok=True)


def is_over(number: int, fetch: Get) -> bool:
    """Not in the list is not proof: ask for this one."""
    try:
        return fetch(f"{API}/{number}")["state"] == "closed"
    except urllib.error.HTTPError as exc:
        if exc.code in (404, 410):  # deleted
            return True
        raise


def run(tasks: Path, fetch: Get, now: int) -> tuple[int, list[str]]:
    if not tasks.is_dir():
        raise ValueError("the folder of tasks is not there")
    alerts, said, failed = open_alerts(fetch), [], False
    mine: dict[int, list[tuple[int, Path]]] = {n: [] for n in alerts}
    for path in tasks.glob("midas-alerte-*.json"):
        if named := re.fullmatch(r"midas-alerte-(\d+)(?:-(\d+))?", path.stem):
            mine.setdefault(int(named[1]), []).append((int(named[2] or 1), path))
    for number, found in sorted(mine.items()):
        times, path = max(found, default=(0, tasks / f"midas-alerte-{number}.json"))
        try:
            # `alertClosed` is ours: the alert itself ended, whoever closed the task.
            task = json.loads(path.read_text("utf-8")) if found else {"alertClosed": True}
            over = "alertClosed" in task
            if number in alerts and over:
                if times:
                    path = tasks / f"midas-alerte-{number}-{times + 1}.json"
                write(path, {
                    "addedAt": now, "id": path.stem, "project": "my-trading-app", "status": "open",
                    "text": f"My Trading App : {alerts[number]} {PAGE}/{number}", "who": "owner"})
                said.append(f"opened {path.stem}")
            elif number not in alerts and not over and is_over(number, fetch):
                ended = {"status": "done", "endedAt": now} if task["status"] == "open" else {}
                write(path, {**task, **ended, "alertClosed": now})
                said += [f"closed {path.stem}"] if ended else []
        except Exception as exc:  # noqa: BLE001 - one damaged task must not keep the others open
            failed = True
            said.append(f"could not treat {path.stem}: {type(exc).__name__}")
    return 2 if failed else 1 if alerts else 0, said


def main() -> int:
    try:
        code, said = run(TASKS, get, int(time.time() * 1000))
    except Exception as exc:  # noqa: BLE001 - whatever it is, nobody could look
        print(f"{time.strftime('%F %T')} could not look: {type(exc).__name__}: {exc}")
        return 2
    print(f"{time.strftime('%F %T')} {', '.join(said) or 'nothing new'}; {('no alert', 'alerts open', 'not all looked at')[code]}")
    return code


if __name__ == "__main__":
    sys.exit(main())
