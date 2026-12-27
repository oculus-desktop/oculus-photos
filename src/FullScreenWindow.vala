/*
* Copyright (c) 2018 elementary, Inc. (https://elementary.io)
*               2009-2013 Yorba Foundation
*
* This program is free software; you can redistribute it and/or
* modify it under the terms of the GNU Lesser General Public
* License as published by the Free Software Foundation; either
* version 2.1 of the License, or (at your option) any later version.
*
* This program is distributed in the hope that it will be useful,
* but WITHOUT ANY WARRANTY; without even the implied warranty of
* MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
* General Public License for more details.
*
* You should have received a copy of the GNU General Public
* License along with this program; if not, write to the
* Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
* Boston, MA 02110-1301 USA
*/

public class FullscreenWindow : PageWindow {
    public const int TOOLBAR_DISMISSAL_SEC = 2;
    public const int TOOLBAR_CHECK_DISMISSAL_MSEC = 500;

    private Gtk.Revealer revealer;
    private Gtk.ActionBar toolbar;
    private Gtk.ToggleButton pin_button;
    private int64 left_toolbar_time = 0;
    private bool switched_to = false;
    private double pointer_y = 0;

    public bool auto_dismiss_toolbar { get; set; default = true; }

    public FullscreenWindow (Page page) {
        set_current_page (page);

        pin_button = new Gtk.ToggleButton ();
        pin_button.child = icon_image ("view-pin-symbolic", Gtk.IconSize.LARGE);
        pin_button.tooltip_text = _("Pin the toolbar open");
        pin_button.bind_property ("active", this, "auto-dismiss-toolbar", GLib.BindingFlags.INVERT_BOOLEAN);

        var close_button = icon_button ("window-restore-symbolic", Gtk.IconSize.LARGE);
        close_button.tooltip_text = _("Leave fullscreen");
        close_button.clicked.connect (on_close);

        toolbar = page.get_toolbar ();
        toolbar.halign = Gtk.Align.CENTER;
        toolbar.margin_top = toolbar.margin_bottom = 6;
        toolbar.margin_start = toolbar.margin_end = 6;
        toolbar.add_css_class ("overlay-toolbar");
        // Only as wide as what is on it: an action bar gives both its ends the width of the wider one
        toolbar.get_first_child ().get_first_child ().layout_manager = new Gtk.BoxLayout (Gtk.Orientation.HORIZONTAL);

        if (page is SlideshowPage) {
            // slideshow page doesn't own toolbar to hide it, subscribe to signal instead
            ((SlideshowPage) page).hide_toolbar.connect (hide_toolbar);
        } else {
            // only non-slideshow pages should have pin button
            toolbar.pack_end (pin_button);
        }

        page.set_cursor_hide_time (TOOLBAR_DISMISSAL_SEC * 1000);
        page.start_cursor_hiding ();

        toolbar.pack_end (close_button);

        revealer = new Gtk.Revealer ();
        revealer.halign = Gtk.Align.CENTER;
        revealer.valign = Gtk.Align.END;
        revealer.transition_type = Gtk.RevealerTransitionType.CROSSFADE;
        revealer.child = toolbar;

        var overlay = new Gtk.Overlay ();
        overlay.child = page;
        overlay.add_overlay (revealer);

        child = overlay;

        var motion = new Gtk.EventControllerMotion ();
        motion.motion.connect ((x, y) => {
            pointer_y = y;
            if (!revealer.reveal_child) {
                invoke_toolbar ();
            }
        });
        motion.leave.connect (() => {
            pointer_y = 0;
        });
        ((Gtk.Widget) this).add_controller (motion);

        var keys = new Gtk.EventControllerKey ();
        keys.propagation_phase = Gtk.PropagationPhase.CAPTURE;
        keys.key_pressed.connect ((keyval) => {
            // check for an escape/abort
            if (keyval == Gdk.Key.F11 || keyval == Gdk.Key.Escape) {
                on_close ();
                return true;
            }

            return false;
        });
        ((Gtk.Widget) this).add_controller (keys);

        close_request.connect (() => {
            on_close ();
            AppWindow.get_instance ().close ();
            return true;
        });

        // on the monitor the app's window is on
        var monitor = AppWindow.get_instance ().get_display ().get_monitor_at_surface (
            AppWindow.get_instance ().get_surface ());
        set_default_size (monitor.get_geometry ().width, monitor.get_geometry ().height);
        fullscreen_on_monitor (monitor);

        map.connect (() => {
            if (!switched_to) {
                get_current_page ().switched_to ();
                switched_to = true;
            }
        });

        // start off with toolbar invoked, as a clue for the user
        invoke_toolbar ();

        page.grab_focus ();
    }

    private void on_close () {
        hide_toolbar ();

        AppWindow.get_instance ().end_fullscreen ();
    }

    public new void close () {
        on_close ();
    }

    public override void dispose () {
        Page? page = get_current_page ();
        clear_current_page ();

        if (page != null) {
            page.stop_cursor_hiding ();
            page.switching_from ();
        }

        base.dispose ();
    }

    private bool is_pointer_in_toolbar () {
        int threshold = get_height ();
        if (revealer.reveal_child) {
            threshold -= toolbar.get_height ();
        }

        return pointer_y >= threshold;
    }

    private void invoke_toolbar () {
        revealer.reveal_child = true;

        Timeout.add (TOOLBAR_CHECK_DISMISSAL_MSEC, on_check_toolbar_dismissal);
    }

    private bool on_check_toolbar_dismissal () {
        if (!revealer.reveal_child)
            return false;

        // if dismissal is disabled, keep open but keep checking
        if (!auto_dismiss_toolbar) {
            return true;
        }

        // if the pointer is in toolbar range, keep it alive, but keep checking
        if (is_pointer_in_toolbar ()) {
            left_toolbar_time = 0;

            return true;
        }

        // if this is the first time noticed, start the timer and keep checking
        if (left_toolbar_time == 0) {
            left_toolbar_time = time_t ();

            return true;
        }

        // see if enough time has elapsed
        int64 now = time_t ();
        assert (now >= left_toolbar_time);

        if (now - left_toolbar_time < TOOLBAR_DISMISSAL_SEC)
            return true;

        hide_toolbar ();

        return false;
    }

    private void hide_toolbar () {
        revealer.reveal_child = false;
        left_toolbar_time = 0;
    }
}
