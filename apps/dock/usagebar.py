"""The dock's plan meters: two small lines in the bar, the details on a click."""
import os
import threading

from gi.repository import GLib, Gtk

import usage

EVERY = 300  # seconds; the services turn away anything that asks much more often


class UsageButton(Gtk.MenuButton):
    def __init__(self, home=None):
        super().__init__(valign=Gtk.Align.CENTER, tooltip_text="Claude and OpenCode usage")
        self.home = home or os.path.expanduser("~")
        self.add_css_class("usage")
        self.update_property([Gtk.AccessibleProperty.LABEL], ["Claude and OpenCode usage"])
        self.busy = False
        lines = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        self.labels = {}
        for name, _ask in usage.SERVICES:
            label = Gtk.Label(label=name + " –", xalign=0)
            lines.append(label)
            self.labels[name] = label
        self.set_child(lines)
        self.details = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        self.details.set_size_request(260, -1)
        popover = Gtk.Popover(has_arrow=False)
        popover.add_css_class("panel")
        popover.set_child(self.details)
        self.set_popover(popover)
        self.set_visible(usage.present(self.home))
        GLib.timeout_add_seconds(EVERY, self.refresh)
        self.refresh()

    def refresh(self):
        self.set_visible(usage.present(self.home))
        if self.get_visible() and not self.busy:
            self.busy = True
            threading.Thread(target=self._ask, daemon=True).start()
        return True

    def _ask(self):
        GLib.idle_add(self.show_results, usage.read(self.home))

    def show_results(self, results):
        self.busy = False
        while self.details.get_first_child():
            self.details.remove(self.details.get_first_child())
        for name, result in results.items():
            windows, problem, past = result
            self.labels[name].set_label("%s %s" % (name, usage.short(result)))
            title = Gtk.Label(label=name, xalign=0)
            title.add_css_class("tile-title")
            self.details.append(title)
            for window, used, reset in windows:
                text = "%s: %d%% used" % (window, round(used))
                if reset:
                    text += ", " + usage.resets(reset)
                self.details.append(Gtk.Label(label=text, xalign=0))
                self.details.append(Gtk.LevelBar(min_value=0, max_value=1, value=used / 100))
            if problem:
                note = Gtk.Label(label=problem, xalign=0, wrap=True, max_width_chars=34)
                note.add_css_class("dim")
                self.details.append(note)
            for label, tokens, dollars in past:
                self.details.append(Gtk.Label(label="%s: %s" % (label, usage.amount(tokens, dollars)), xalign=0))
        return False
