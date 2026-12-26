/*
* Copyright 2021 elementary, Inc. <https://elementary.io>
*           2011-2013 Yorba Foundation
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

// A tool's controls, floating over the photo. GTK 4 cannot place windows, so the page draws it over its view, where
// it can be dragged about.
public abstract class EditingTools.EditingToolWindow : Gtk.Box {
    public Gtk.Grid content_area { get; private set; }
    public unowned Gtk.Window transient_for { get; construct; }

    public signal void key_pressed (KeyEvent event);

    protected EditingToolWindow (Gtk.Window container) {
        Object (transient_for: container);
    }

    construct {
        halign = Gtk.Align.START;
        valign = Gtk.Align.START;
        add_css_class ("background");
        add_css_class ("tool-window");

        content_area = new Gtk.Grid () {
            margin_top = 12,
            margin_bottom = 12,
            margin_start = 12,
            margin_end = 12
        };
        append (content_area);

        var keys = new Gtk.EventControllerKey ();
        keys.key_pressed.connect ((keyval, keycode, state) => {
            key_pressed (new KeyEvent (keyval, keycode, state));
            return false;
        });
        add_controller (keys);

        // Dragged by any part that is not a control
        var drag = new Gtk.GestureDrag ();
        drag.drag_update.connect ((offset_x, offset_y) => {
            move_to (margin_start + (int) offset_x, margin_top + (int) offset_y);
        });
        add_controller (drag);
    }

    public void move_to (int x, int y) {
        var parent_widget = get_parent ();
        if (parent_widget != null) {
            x = x.clamp (0, int.max (0, parent_widget.get_width () - get_width ()));
            y = y.clamp (0, int.max (0, parent_widget.get_height () - get_height ()));
        }

        margin_start = int.max (0, x);
        margin_top = int.max (0, y);
    }

    public void get_position (out int x, out int y) {
        x = margin_start;
        y = margin_top;
    }

    public void present () {
        visible = true;
    }
}
