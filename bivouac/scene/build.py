# Usage: uv run --no-project python scene/build.py  -> for each folder of landscapes/, pages/<name>.html (the app) and pages/<name>-demo.html (mock-up row, fake data)
import base64, json, pathlib, re

D = pathlib.Path(__file__).parent
read = lambda n: (D / n).read_text(encoding="utf-8")
page = read("template.html")
kept = {"": "APP", "-demo": "DEMO"}
(D / "pages").mkdir(exist_ok=True)
for old in (D / "pages").glob("*.html"):  # a landscape that was renamed must not stay in the app
    old.unlink()
places = sorted(p.parent for p in D.glob("landscapes/*/assets.json"))
assert places, "no landscape"
# One closure for all of them: a second function of the same name would take the place of the first without a word.
names = re.findall(r"^(?:async )?function (\w+)", "\n".join(read(f) for f in ("scene.js", "rooms.js", "plans.js", "memory.js", "answer.js")), re.M)
assert len(names) == len(set(names)), sorted(n for n in set(names) if names.count(n) > 1)
for place, (end, keep) in ((p, k) for p in places for k in kept.items()):
    img = {f.stem: "data:image/webp;base64," + base64.b64encode(f.read_bytes()).decode() for f in sorted((place / "assets").glob("*.webp"))}
    assets = json.dumps({"map": json.loads((place / "assets.json").read_text(encoding="utf-8")), "img": img}, separators=(",", ":"))
    name = f"pages/{place.name}{end}.html"
    t = page
    for part in kept.values():  # <!--DEMO ... DEMO--> and <!--APP ... APP-->: each page keeps its own part
        t = re.sub(rf"<!--{part}\n(.*?){part}-->\n", (lambda m: m[1]) if part == keep else "", t, flags=re.S)
    for mark, text in (("/*STATE*/", read("state.js")), ("/*SIM*/", read("sim.js")), ("/*DEMOJS*/", read("demo.js")), ("/*MARKDOWN*/", read("markdown.js")), ("/*SCENE*/", read("scene.js")), ("/*ROOMS*/", read("rooms.js")), ("/*PLANS*/", read("plans.js")), ("/*PASSAGES*/", read("passages.js")), ("/*MEMORY*/", read("memory.js")), ("/*ANSWER*/", read("answer.js")), ("/*MAP*/", read("map.js")), ("/*ASSETS*/", assets), ("/*SALT*/", read("salt.txt").strip())):
        t = t.replace(mark, text)
    left = re.findall(r"/\*(?:STATE|MARKDOWN|MAP|ROOMS|PLANS|PASSAGES|MEMORY|ANSWER|SIM|DEMOJS|SCENE|ASSETS|SALT)\*/|<!--(?:APP|DEMO)\n", t)
    assert not left and "SIM" in t if keep == "DEMO" else not left and "SIM." not in t, (name, left)
    (D / name).write_text(t, encoding="utf-8")
    print(name, len(t) // 1024, "KB", len(img), "pictures")
