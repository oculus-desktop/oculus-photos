/*
* Copyright (c) 2018 elementary, Inc. (https://elementary.io),
                2009-2013 Yorba Foundation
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

// PageWindow is a Gtk.Window with essential functions for hosting a Page.  There may be more than
// one PageWindow in the system, and closing one does not imply exiting the application.
//
// PageWindow offers support for hosting a single Page; multiple Pages must be handled by the
// subclass.  A subclass should set current_page to the user-visible Page for it to receive
// various notifications.  It is the responsibility of the subclass to notify Pages when they're
// switched to and from, and other aspects of the Page interface.
public abstract class PageWindow : Gtk.ApplicationWindow {
    private Page current_page = null;
    private int busy_counter = 0;
    private Gtk.ShortcutController? page_shortcuts = null;

    protected virtual void switched_pages (Page? old_page, Page? new_page) {
    }

    construct {
        // the current page needs to know when modifier keys are pressed, before whatever has the focus acts on them
        var keys = new Gtk.EventControllerKey ();
        keys.propagation_phase = Gtk.PropagationPhase.CAPTURE;
        keys.key_pressed.connect (on_key_pressed);
        keys.key_released.connect (on_key_released);
        ((Gtk.Widget) this).add_controller (keys);

        notify["is-active"].connect (() => {
            if (current_page != null && is_active) {
                current_page.notify_app_focus_in ();
            } else if (current_page != null) {
                current_page.notify_app_focus_out ();
            }
        });

        // The display reports the window's size, not its place
        notify["default-width"].connect (on_size_changed);
        notify["default-height"].connect (on_size_changed);
    }

    private void on_size_changed () {
        if (current_page != null) {
            current_page.notify_configure_event ();
        }
    }

    public Page? get_current_page () {
        return current_page;
    }

    public virtual void set_current_page (Page page) {
        if (current_page != null)
            current_page.clear_container ();

        Page? old_page = current_page;
        current_page = page;
        current_page.set_container (this);
        use_shortcuts_of (page);

        switched_pages (old_page, page);
    }

    public virtual void clear_current_page () {
        if (current_page != null)
            current_page.clear_container ();

        Page? old_page = current_page;
        current_page = null;
        use_shortcuts_of (null);

        switched_pages (old_page, null);
    }

    // The window's keyboard shortcuts follow the page shown
    private void use_shortcuts_of (Page? page) {
        var widget = (Gtk.Widget) this;
        if (page_shortcuts != null) {
            widget.remove_controller (page_shortcuts);
            page_shortcuts = null;
        }

        widget.insert_action_group ("page", page == null ? null : page.get_action_group ().gactions);
        if (page != null) {
            page_shortcuts = page.get_action_group ().create_shortcuts ();
            widget.add_controller (page_shortcuts);
        }
    }

    private bool typing () {
        var focus = get_focus ();
        return focus is Gtk.Text || focus is Gtk.TextView;
    }

    private bool on_key_pressed (uint keyval, uint keycode, Gdk.ModifierType state) {
        // What is being typed is the entry's; Escape still reaches the page
        if (typing () && keyval != Gdk.Key.Escape) {
            return false;
        }

        return on_window_key_pressed (new KeyEvent (keyval, keycode, state));
    }

    // Keys reach the window before the widget that has the focus
    protected virtual bool on_window_key_pressed (KeyEvent event) {
        return current_page != null && current_page.notify_app_key_pressed (event);
    }

    private void on_key_released (uint keyval, uint keycode, Gdk.ModifierType state) {
        if (!typing () && current_page != null) {
            current_page.notify_app_key_released (new KeyEvent (keyval, keycode, state));
        }
    }

    public void set_busy_cursor () {
        if (busy_counter++ > 0)
            return;

        set_cursor_from_name ("wait");
        spin_event_loop ();
    }

    public void set_normal_cursor () {
        if (busy_counter <= 0) {
            busy_counter = 0;
            return;
        } else if (--busy_counter > 0) {
            return;
        }

        set_cursor_from_name (null);
        spin_event_loop ();
    }
}
