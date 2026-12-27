/*
* Copyright (c) 2016 elementary LLC. (https://github.com/elementary/photos)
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
*
* Authored by: Corentin Noël <corentin@elementary.io>
*/

public class EditableTitle : Gtk.Box {
    public signal void changed (string new_title);
    private Gtk.Label title;
    private Gtk.Entry entry;
    private Gtk.Stack stack;
    private Gtk.Box grid;

    public string text {
        get {
            return title.label;
        }

        set {
            title.label = value;
        }
    }

    private bool editing {
        set {
            if (value) {
                entry.text = title.label;
                stack.set_visible_child (entry);
                entry.grab_focus ();
            } else {
                if (entry.text.strip () != "" && title.label != entry.text) {
                    title.label = entry.text;
                    changed (entry.text);
                }

                stack.set_visible_child (grid);
            }
        }
    }

    public EditableTitle (string? title_name) {
        valign = Gtk.Align.CENTER;

        title = new Gtk.Label (title_name);
        title.ellipsize = Pango.EllipsizeMode.END;
        title.add_css_class ("title-3");
        title.hexpand = true;
        title.xalign = 0;

        var edit_button = new Gtk.Button ();
        edit_button.child = icon_image ("document-edit-symbolic", Gtk.IconSize.NORMAL);
        edit_button.add_css_class ("flat");
        var button_revealer = new Gtk.Revealer ();
        button_revealer.valign = Gtk.Align.CENTER;
        button_revealer.transition_type = Gtk.RevealerTransitionType.CROSSFADE;
        button_revealer.child = edit_button;

        grid = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
        grid.valign = Gtk.Align.CENTER;
        grid.append (title);
        grid.append (button_revealer);

        entry = new Gtk.Entry ();
        entry.secondary_icon_name = "go-jump-symbolic";

        stack = new Gtk.Stack ();
        stack.transition_type = Gtk.StackTransitionType.CROSSFADE;
        stack.add_child (grid);
        stack.add_child (entry);
        stack.hexpand = true;
        append (stack);

        var motion = new Gtk.EventControllerMotion ();
        motion.enter.connect (() => button_revealer.set_reveal_child (true));
        motion.leave.connect (() => button_revealer.set_reveal_child (false));
        add_controller (motion);

        var click = new Gtk.GestureClick ();
        click.pressed.connect (() => {
            editing = true;
        });
        title.add_controller (click);

        edit_button.clicked.connect (() => {
            editing = true;
        });

        entry.activate.connect (() => {
            editing = false;
        });

        var focus = new Gtk.EventControllerFocus ();
        focus.leave.connect (() => {
            editing = false;
        });
        entry.add_controller (focus);

        entry.icon_release.connect ((p0) => {
            if (p0 == Gtk.EntryIconPosition.SECONDARY) {
                editing = false;
            }
        });
    }
}
