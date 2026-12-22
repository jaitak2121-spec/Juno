"""Offline editor for Orion Android handoff files."""

import json
import os
from datetime import date, datetime, timedelta
from pathlib import Path
import tempfile
import time
import tkinter as tk
from tkinter import filedialog, messagebox, ttk
import webbrowser
from urllib.parse import urlsplit
from zoneinfo import ZoneInfo


MAX_BYTES = 4 * 1024 * 1024
STATUSES = ("Considering", "Committed", "Passed", "Finished")


def load_handoff(path):
    with Path(path).open("rb") as file:
        data = file.read(MAX_BYTES + 1)
    if len(data) > MAX_BYTES:
        raise ValueError("The file exceeds 4 MB.")
    document = json.loads(data)
    if not isinstance(document, dict) or document.get("format") != "opportunity-desk" or document.get("version") != 1:
        raise ValueError("Choose a version 1 Orion handoff file.")
    for key in ("opportunities", "goals", "sessions", "checkIns", "targets", "focus"):
        rows = document.get(key, [])
        if not isinstance(rows, list) or any(not isinstance(row, dict) for row in rows):
            raise ValueError(f"The {key} section is invalid.")
    checklists = document.get("checklists", {})
    if not isinstance(checklists, dict) or any(
        not isinstance(labels, list) or any(not isinstance(label, str) for label in labels)
        for labels in checklists.values()
    ):
        raise ValueError("The checklists section is invalid.")
    return document


def file_stamp(path):
    stat = path.stat()
    return stat.st_ino, stat.st_size, stat.st_mtime_ns


def target_progress(target, sessions):
    start = date.fromisoformat(target["date"])
    zone = ZoneInfo(target["zone"])
    from_ms = int(datetime.combine(start, datetime.min.time(), zone).timestamp() * 1000)
    end = start + timedelta(days=7 if target.get("weekly") else 1)
    until_ms = int(datetime.combine(end, datetime.min.time(), zone).timestamp() * 1000)
    matching = [row for row in sessions if from_ms <= row.get("endedAt", 0) < until_ms]
    seconds = sum(max(0, row.get("seconds", 0)) for row in matching)
    minutes = target["minutes"]
    percent = min(9999, int(100 * seconds / (60 * minutes) + 0.5))
    return int(seconds / 60 + 0.5), minutes, percent, sum(row.get("completed") is True for row in matching)


def write_handoff(path, document):
    contents = json.dumps(document, ensure_ascii=False, indent=2).encode("utf-8")
    if len(contents) > MAX_BYTES:
        raise ValueError("The handoff exceeds 4 MB.")
    path = Path(path)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as file:
            temporary = Path(file.name)
            file.write(contents)
        os.replace(temporary, path)
    finally:
        if temporary is not None and temporary.exists():
            temporary.unlink()


def apply_edits(row, values, stamp=None):
    if all(row.get(key) == value for key, value in values.items()):
        return False
    if "week" in values and row.get("week") != values["week"]:
        values = {**values, "done": False}
    now = time.time_ns() // 1_000_000 if stamp is None else stamp
    if "completed" in values and row.get("completed", 0) != values["completed"]:
        previous = row.get("stepCompletedAt", [])
        before = int(row.get("completed", 0))
        dates = [previous[i] if i < len(previous) else (0 if i < before else now)
                 for i in range(values["completed"])]
        values = {**values, "stepCompletedAt": dates}
    if "done" in values and bool(row.get("done")) != values["done"]:
        values = {**values, "completedAt": now if values["done"] else 0}
    row.update(values)
    row["updatedAt"] = max(now, int(row.get("updatedAt", 0)) + 1)
    return True


class Desk:
    def __init__(self, root):
        self.root = root
        self.document = None
        self.dirty = False
        self.editor = None
        root.title("Orion")
        root.minsize(700, 500)
        root.protocol("WM_DELETE_WINDOW", self.close)
        toolbar = ttk.Frame(root, padding=12)
        toolbar.pack(fill="x")
        ttk.Button(toolbar, text="Open handoff", command=self.open).pack(side="left")
        ttk.Button(toolbar, text="Save changes", command=self.save_shared).pack(side="left", padx=(8, 0))
        ttk.Button(toolbar, text="Save handoff as…", command=self.save).pack(side="left", padx=8)
        ttk.Button(toolbar, text="Remote access setup", command=self.remote_setup).pack(side="left")
        self.status = ttk.Label(toolbar, text="Open a file exported from Android.")
        self.status.pack(side="left", padx=6)

        panes = ttk.PanedWindow(root, orient="horizontal")
        panes.pack(fill="both", expand=True, padx=12, pady=(0, 12))
        sidebar = ttk.Frame(panes, padding=8)
        panes.add(sidebar, weight=1)
        self.kind = ttk.Combobox(sidebar, state="readonly", values=("Opportunities", "Goals", "Prep history", "Check-ins",
                                                                    "Targets", "Focus blocks"))
        self.kind.current(0)
        self.kind.pack(fill="x")
        self.kind.bind("<<ComboboxSelected>>", self.refresh)
        self.list = tk.Listbox(sidebar, exportselection=False, width=30)
        self.list.pack(fill="both", expand=True, pady=(8, 0))
        self.list.bind("<<ListboxSelect>>", self.select)

        right = ttk.Frame(panes, padding=8)
        panes.add(right, weight=3)
        canvas = tk.Canvas(right, highlightthickness=0)
        scrollbar = ttk.Scrollbar(right, orient="vertical", command=canvas.yview)
        scrollbar.pack(side="right", fill="y")
        canvas.pack(side="left", fill="both", expand=True)
        canvas.configure(yscrollcommand=scrollbar.set)
        self.details = ttk.Frame(canvas, padding=4)
        window = canvas.create_window((0, 0), window=self.details, anchor="nw")
        self.details.bind("<Configure>", lambda _: canvas.configure(scrollregion=canvas.bbox("all")))
        canvas.bind("<Configure>", lambda event: canvas.itemconfigure(window, width=event.width))

    def close(self):
        if not self.flush():
            return
        if not self.dirty or messagebox.askyesno("Unsaved changes", "Close and discard edits to this copy?"):
            self.root.destroy()

    def remote_setup(self):
        panel = tk.Toplevel(self.root)
        panel.title("Control this laptop from your phone")
        content = ttk.Frame(panel, padding=16)
        content.pack(fill="both", expand=True)
        instructions = (
            "1. Install and open RustDesk here and on your Android phone.\n\n"
            "2. On a Mac, grant Screen Recording and Accessibility to RustDesk when you’re ready.\n\n"
            "3. In Orion on your phone, go to Today → Remote laptop and enter the ID shown in RustDesk here.\n\n"
            "4. Tap Connect in RustDesk and approve or authenticate the session in RustDesk."
        )
        ttk.Label(content, text=instructions, justify="left", wraplength=440).pack(anchor="w")
        ttk.Button(content, text="Get RustDesk", command=lambda: webbrowser.open(
            "https://github.com/rustdesk/rustdesk/releases/latest")).pack(anchor="w", pady=(12, 4))
        ttk.Button(content, text="Mac setup guide", command=lambda: webbrowser.open(
            "https://rustdesk.com/docs/en/client/mac/")).pack(anchor="w")

    def open(self):
        if not self.flush():
            return
        if self.dirty and not messagebox.askyesno("Unsaved changes", "Open another file and discard these edits?"):
            return
        path = filedialog.askopenfilename(filetypes=[("Handoff JSON", "*.json"), ("All files", "*")])
        if not path:
            return
        try:
            source = Path(path)
            stamp = file_stamp(source)
            document = load_handoff(source)
            if file_stamp(source) != stamp:
                raise ValueError("The shared file changed while opening. Try opening it again.")
        except (ValueError, OSError) as error:
            messagebox.showerror("Could not open handoff", str(error))
            return
        self.document = document
        self.source = source
        self.source_stamp = stamp
        self.dirty = False
        self.editor = None
        self.status.configure(text=Path(path).name)
        self.refresh()

    def save(self):
        if self.document is None or not self.flush():
            return
        path = filedialog.asksaveasfilename(defaultextension=".json", initialfile="orion-edited.json",
                                            filetypes=[("Handoff JSON", "*.json")])
        if not path:
            return
        try:
            write_handoff(path, self.document)
        except (ValueError, OSError) as error:
            messagebox.showerror("Could not save handoff", str(error))
            return
        self.dirty = False
        self.status.configure(text=f"Saved {Path(path).name} · import on Android")
        self.source = Path(path)
        self.source_stamp = file_stamp(self.source)

    def save_shared(self):
        if self.document is None or not self.flush() or not self.dirty:
            return
        try:
            if self.source_stamp != file_stamp(self.source):
                raise ValueError("The file changed since you opened it. Save a new copy and merge it on Android.")
            write_handoff(self.source, self.document)
            self.source_stamp = file_stamp(self.source)
        except (ValueError, OSError) as error:
            messagebox.showerror("Could not update shared plan", str(error))
            return
        self.dirty = False
        self.status.configure(text=f"Saved {self.source.name} · refresh on Android")

    def flush(self):
        if self.editor is None:
            return True
        try:
            self.dirty = self.editor() or self.dirty
            return True
        except ValueError as error:
            messagebox.showerror("Check your edits", str(error))
            return False

    def refresh(self, _event=None):
        if not self.flush():
            self.kind.current(self.collection)
            return
        self.editor = None
        for child in self.details.winfo_children():
            child.destroy()
        self.list.delete(0, "end")
        self.collection = self.kind.current()
        key = ("opportunities", "goals", "sessions", "checkIns", "targets", "focus")[self.collection]
        self.rows = (self.document or {}).get(key, [])
        for row in self.rows:
            self.list.insert("end", row.get("date") or row.get("title") or "Untitled")
        if self.rows:
            self.list.selection_set(0)
            self.select()
        elif self.document is not None:
            ttk.Label(self.details, text="No entries in this handoff file.").pack(anchor="w")

    def select(self, _event=None):
        selected = self.list.curselection()
        if not selected:
            return
        if not self.flush():
            self.list.selection_clear(0, "end")
            self.list.selection_set(self.selected)
            return
        self.selected = selected[0]
        self.editor = None
        for child in self.details.winfo_children():
            child.destroy()
        row = self.rows[self.selected]
        ttk.Label(self.details, text=row.get("title") or row.get("date") or "Details",
                  font=("TkDefaultFont", 17, "bold"), wraplength=340).pack(anchor="w", pady=(0, 12))
        if self.collection == 0:
            self.opportunity(row)
        elif self.collection == 1:
            self.goal(row)
        elif self.collection == 2:
            self.label(f'{row.get("step", "")} · {row.get("seconds", 0) / 60:.1f} minutes')
        elif self.collection == 3:
            self.label(f'Mood {row.get("mood", "—")}/5 · Energy {row.get("energy", "—")}/5')
            self.label(row.get("note", ""))
        elif self.collection == 4:
            try:
                actual, target, percent, done = target_progress(row, self.document.get("sessions", []))
                self.label(f'{row["date"]} · {actual} / {target} min · {percent}%')
                self.label(f"{done} steps completed in logged sessions")
            except (KeyError, ValueError, TypeError, ZeroDivisionError):
                self.label("This target’s data could not be read.")
        else:
            self.label(row.get("step", ""))
            try:
                start = datetime.fromtimestamp(row["start"] / 1000)
                end = datetime.fromtimestamp(row["end"] / 1000)
                self.label(f"{start:%a %d %b, %H:%M} · {(end - start).total_seconds() / 60:.0f} minutes")
            except (KeyError, ValueError, TypeError, OverflowError, OSError):
                self.label("Time unavailable")
            done = tk.BooleanVar(value=bool(row.get("doneAt")))
            ttk.Checkbutton(self.details, text="Focus block complete", variable=done).pack(anchor="w")
            def save_focus():
                if done.get() == bool(row.get("doneAt")):
                    return False
                stamp = time.time_ns() // 1_000_000
                return apply_edits(row, {"doneAt": stamp if done.get() else 0}, stamp=stamp)
            self.editor = save_focus

    def label(self, value):
        ttk.Label(self.details, text=value, wraplength=340).pack(anchor="w", pady=4)

    def text_field(self, label, value):
        self.label(label)
        entry = tk.Text(self.details, height=3, width=32, wrap="word")
        entry.insert("1.0", value)
        entry.pack(fill="x", pady=(0, 6))
        return lambda: entry.get("1.0", "end-1c").strip()

    def opportunity(self, row):
        self.label(row.get("type", "Other"))
        for key, label in (("deadline", "Registration"), ("event", "Event"), ("submission", "Submission")):
            if row.get(key):
                self.label(" · ".join(filter(None, (label, row[key], row.get(key + "Time"), row.get(key + "Zone")))))
        link = row.get("link", "")
        parsed = urlsplit(link)
        if parsed.scheme in ("https", "http") and parsed.hostname:
            ttk.Button(self.details, text="Open source", command=lambda: webbrowser.open(link)).pack(anchor="w")
        status = ttk.Combobox(self.details, values=STATUSES, state="readonly")
        status.set(row.get("state", STATUSES[0]))
        status.pack(anchor="w", pady=5)
        self.label("Prep checklist")
        checklists = self.document.get("checklists", {})
        labels = checklists.get(row.get("type"), checklists.get("Other", []))
        done = min(max(int(row.get("completed", 0)), 0), len(labels))
        progress = tk.IntVar(value=done)
        for position, label in enumerate(labels, 1):
            ttk.Radiobutton(self.details, text=f"{position}. {label}", variable=progress, value=position).pack(anchor="w", pady=2)
        if labels:
            ttk.Radiobutton(self.details, text="No steps completed", variable=progress, value=0).pack(anchor="w", pady=2)
        for slot in row.get("prepPlan", []):
            try:
                start = datetime.fromtimestamp(slot["start"] / 1000)
                self.label(f'{start:%a %d %b, %H:%M} · {slot.get("label", "Prep")}')
            except (KeyError, ValueError, TypeError, OverflowError, OSError):
                continue
        note = self.text_field("Opportunity notes", row.get("notes", ""))
        self.editor = lambda: apply_edits(row, {"state": status.get(), "notes": note(),
                                                "completed": progress.get() if labels else row.get("completed", 0)})

    def goal(self, row):
        target = self.text_field("Long-term outcome", row.get("long", ""))
        month = self.text_field("Monthly milestone", row.get("month", ""))
        week = self.text_field("Weekly action", row.get("week", ""))
        done = tk.BooleanVar(value=bool(row.get("done")))
        ttk.Checkbutton(self.details, text="Weekly action complete", variable=done).pack(anchor="w")

        def save_goal():
            values = {"long": target(), "month": month(), "week": week(), "done": done.get()}
            if not all(values[key] for key in ("long", "month", "week")):
                raise ValueError("Fill in the outcome, milestone, and weekly action.")
            return apply_edits(row, values)

        self.editor = save_goal


if __name__ == "__main__":
    window = tk.Tk()
    Desk(window)
    window.geometry("820x640")
    window.mainloop()
