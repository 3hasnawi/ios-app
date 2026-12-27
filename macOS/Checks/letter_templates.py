"""Run MacLedger against a synthetic refunds.zip. No live application store is used."""
import base64
import zipfile
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

engine, fixture = (Path(value).resolve() for value in sys.argv[1:])
with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    shutil.copyfile(fixture, root / "base.zip")

    def run(**request):
        request["month"] = "تشرين الثاني 2026"
        (root / "request.json").write_text(json.dumps(request))
        subprocess.run([engine, root], check=True, capture_output=True)
        response = json.loads((root / "result.json").read_text())
        assert not response.get("error"), response
        return response

    library = run(operation="letters", action="list")
    kinds = [item["kind"] for item in library["builtin"]]
    expected = {}
    for kind in kinds + ["custom"]:
        form = library["blank"] if kind == "custom" else run(operation="letters", action="open", kind=kind)["template"]
        if kind in ("food_company", "food_tax"):
            form["foodContractReference"] = "١٢٣ / ٢٠٢٦"
        form["firstSigner"] = "اسم تجريبي"
        if kind in ("rafidain_group", "other_banks_group"):
            form["firstSigner"] = "الأول" if kind == "rafidain_group" else "عضو تجريبي"
            form["secondSigner"] = "الثاني"
            form["thirdSigner"] = "الثالث"
            assert "وكالة" in form["header"]
        form["body"] = "يرجى التفضل بالاطلاع وإجراء اللازم ومفاتحة الجهات المختصة\u2028" + form["body"]
        expected[kind] = dict(form)
        if kind != "custom":
            for field in ("firstSigner", "secondSigner", "thirdSigner"):
                expected[kind][field] = ""
        run(operation="letterLayout", action="preview", kind=kind, template=form)
        assert (root / "letter.pdf").read_bytes().startswith(b"%PDF")
        run(operation="letters", action="save", kind=kind, template=form)
        print("PASS preview and save", kind)

    # Reopen the exported ZIP independently of the editor workspace.
    with tempfile.TemporaryDirectory() as fresh:
        shutil.copyfile(root / "backup.zip", Path(fresh) / "base.zip")
        root = Path(fresh)
        archive = run(operation="letters", action="list")
        actual = {item["kind"]: item["template"] for item in archive["builtin"]}
        actual["custom"] = next(t for t in archive["custom"] if t["id"] == expected["custom"]["id"])
        for kind, draft in expected.items():
            for field in ("id", "body", "header", "firstSigner", "secondSigner", "thirdSigner", "recipient"):
                assert actual[kind][field] == draft[field], (kind, field)
            run(operation="letterLayout", action="preview", kind=kind, template=actual[kind])
            assert (root / "letter.pdf").read_bytes().startswith(b"%PDF")
        print("PASS independent restore and regeneration", len(expected))
        run(operation="finance", page="refunds", op="refundSave", id="draft",
            date="2026-11-01", source="اختبار", payer="دافع تجريبي", account="")
        with zipfile.ZipFile(root / "backup.zip") as saved:
            rows = map(json.loads, saved.read("refunds.jsonl").splitlines())
            draft = next(row for row in rows if row["id"] == "draft")
            letters = json.loads(base64.b64decode(draft["contents"]))["letters"]
            for key, kind in [("rafidain", "rafidain_group"), ("otherBanks", "other_banks_group")]:
                for name in ("first", "second", "third"):
                    assert letters[key][name] == expected[kind][name + "Signer"]
        print("PASS independent committee defaults for both draft letters")

    # Changing the payer's defaults must not change a custom book or an archived PDF.
    with tempfile.TemporaryDirectory() as fresh:
        shutil.copyfile(fixture, Path(fresh) / "base.zip")
        root = Path(fresh)
        settings = run(operation="finance", op="bankSettings", page="bank")
        cached = run(operation="report", kind="bankMonthly")["settings"]
        assert cached == settings
        fields = {f["key"]: f["value"] for f in settings["fields"]}
        fields.update(sign1="الأول", sign2="الثاني", sign3="الثالث")
        run(operation="finance", op="bankSettingsSave", page="bank", **fields)
        initial = run(operation="letters", action="list")
        def names(t):
            return [t[k + "Signer"] for k in ("first", "second", "third")]
        for book in initial["builtin"]:
            assert names(book["template"]) == ["الأول", "الثاني", "الثالث"], book["kind"]
        assert not any(names(initial["blank"]))
        t = next(b["template"] for b in initial["builtin"] if b["kind"] == "rafidain_group")
        t["firstSigner"] = "يدوي"
        run(operation="letters", action="save", kind="rafidain_group", template=t)
        (root / "backup.zip").replace(root / "base.zip")
        fields.update(sign1="الجديد", reward="123")
        run(operation="finance", op="bankSettingsSave", page="bank", **fields)
        (root / "backup.zip").replace(root / "base.zip")
        current = run(operation="letters", action="list")
        for book in current["builtin"]:
            assert names(book["template"])[0] == "الجديد", book["kind"]
        run(operation="finance", page="refunds", op="refundSave", id="draft",
            date="2026-11-01", source="اختبار", payer="دافع تجريبي", account="")
        with zipfile.ZipFile(root / "backup.zip") as saved:
            rows = map(json.loads, saved.read("refunds.jsonl").splitlines())
            draft = next(row for row in rows if row["id"] == "draft")
            letters = json.loads(base64.b64decode(draft["contents"]))["letters"]
            for key in ("rafidain", "otherBanks"):
                assert [letters[key][k] for k in ("first", "second", "third")] == ["الجديد", "الثاني", "الثالث"]
        print("PASS cached settings, bank committee, ignored override and both refund groups")

        # Saving only a footer must not restore an override.
        def change_bank(first):
            fields["sign1"] = first
            run(operation="finance", op="bankSettingsSave", page="bank", **fields)
            (root / "backup.zip").replace(root / "base.zip")

        def group_form():
            books = run(operation="letters", action="list")["builtin"]
            return next(b["template"] for b in books if b["kind"] == "rafidain_group")

        def save_group(**changes):
            form = group_form()
            form.update(changes)
            run(operation="letters", action="save", kind="rafidain_group", template=form)
            (root / "backup.zip").replace(root / "base.zip")

        save_group(firstSigner="الجديد")
        save_group(footer="تعديل التذييل")
        change_bank("لجنة جديدة")
        assert group_form()["firstSigner"] == "لجنة جديدة"
        save_group(firstSigner="قديم")
        change_bank("لجنة لاحقة")
        assert group_form()["firstSigner"] == "لجنة لاحقة"
        fields.update(sign2="",sign3="")
        change_bank("")
        assert names(group_form()) == ["","",""]
        save_group(footer="بعد المسح")
        assert names(group_form()) == ["","",""]
        change_bank("اسم\r\nجديد")
        assert names(group_form()) == ["اسم\nجديد","",""]
        print("PASS footer, clearing, unsigned save and normalized signature")
