"""Preview: shows a file the way Space does in Files (GNOME's previewer). Opened without a file, it asks for one."""
import sys

import gi

gi.require_version("Gtk", "4.0")
from gi.repository import Gio, GLib, Gtk  # noqa: E402

BUS = "org.gnome.NautilusPreviewer"


def show(uri, call=None):
    """Hands the file to the previewer, which D-Bus starts if it is not running."""
    if call is None:
        call = Gio.bus_get_sync(Gio.BusType.SESSION, None).call_sync
    # ShowFile(uri, parent window, close if already shown, activation token)
    call(BUS, "/org/gnome/NautilusPreviewer", BUS + "2", "ShowFile", GLib.Variant("(ssbs)", (uri, "", False, "")),
         None, Gio.DBusCallFlags.NONE, 15000, None)


def uri_of(argument):
    return Gio.File.new_for_commandline_arg(argument).get_uri()


def choose():
    """The file the user picks, or None."""
    app = Gtk.Application(application_id="org.heapos.Preview", flags=Gio.ApplicationFlags.NON_UNIQUE)
    picked = []

    def activate(app):
        app.hold()

        def done(dialog, result):
            try:
                picked.append(dialog.open_finish(result).get_uri())
            except GLib.Error:
                pass  # closed without choosing
            app.release()

        Gtk.FileDialog(title="Preview a File").open(None, None, done)

    app.connect("activate", activate)
    app.run([])
    return picked[0] if picked else None


def main(args):
    uri = uri_of(args[0]) if args else choose()
    if not uri:
        return 0
    try:
        show(uri)
    except GLib.Error as error:
        print("Preview could not open the file: %s" % error.message, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
