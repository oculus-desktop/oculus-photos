/*
* Copyright (c) 2011-2013 Yorba Foundation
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

public enum AdjustmentRelation {
    BELOW,
    IN_RANGE,
    ABOVE
}

public enum Direction {
    FORWARD,
    BACKWARD;

    public Transitions.Direction to_transition_direction () {
        switch (this) {
        case FORWARD:
            return Transitions.Direction.FORWARD;

        case BACKWARD:
            return Transitions.Direction.BACKWARD;

        default:
            error ("Unknown Direction %s", this.to_string ());
        }
    }
}

public void spin_event_loop () {
    var context = MainContext.default ();
    while (context.pending ()) {
        context.iteration (false);
    }
}

public AdjustmentRelation get_adjustment_relation (Gtk.Adjustment adjustment, int value) {
    if (value < (int) adjustment.get_value ())
        return AdjustmentRelation.BELOW;
    else if (value > (int) (adjustment.get_value () + adjustment.get_page_size ()))
        return AdjustmentRelation.ABOVE;
    else
        return AdjustmentRelation.IN_RANGE;
}

public Gdk.Rectangle get_adjustment_page (Gtk.Adjustment hadj, Gtk.Adjustment vadj) {
    Gdk.Rectangle rect = Gdk.Rectangle ();
    rect.x = (int) hadj.get_value ();
    rect.y = (int) vadj.get_value ();
    rect.width = (int) hadj.get_page_size ();
    rect.height = (int) vadj.get_page_size ();

    return rect;
}

// Verifies that only the mask bits are set in the modifier field, disregarding mouse and
// key modifers that are not normally of concern (i.e. Num Lock, Caps Lock, etc.).  Mask can be
// one or more bits set, but should only consist of these values:
// * Gdk.ModifierType.SHIFT_MASK
// * Gdk.ModifierType.CONTROL_MASK
// * Gdk.ModifierType.ALT_MASK (Alt)
// * Gdk.ModifierType.SUPER_MASK
// * Gdk.ModifierType.SUPER_MASK
// * Gdk.ModifierType.HYPER_MASK
// * Gdk.ModifierType.META_MASK
public bool has_only_key_modifier (Gdk.ModifierType field, Gdk.ModifierType mask) {
    return (field
            & (Gdk.ModifierType.SHIFT_MASK
               | Gdk.ModifierType.CONTROL_MASK
               | Gdk.ModifierType.ALT_MASK
               | Gdk.ModifierType.MOD3_MASK
               | Gdk.ModifierType.SUPER_MASK
               | Gdk.ModifierType.MOD5_MASK
               | Gdk.ModifierType.SUPER_MASK
               | Gdk.ModifierType.HYPER_MASK
               | Gdk.ModifierType.META_MASK)) == mask;
}

public Gtk.Image icon_image (string name, Gtk.IconSize size) {
    return new Gtk.Image.from_icon_name (name) {
        icon_size = size
    };
}

public Gtk.Button icon_button (string name, Gtk.IconSize size) {
    var button = new Gtk.Button () {
        child = icon_image (name, size)
    };
    button.add_css_class ("image-button");
    return button;
}

// Shows a dialog and waits for its answer, running the main loop meanwhile
public int run_dialog (Gtk.Dialog dialog) {
    var loop = new MainLoop ();
    int answer = Gtk.ResponseType.DELETE_EVENT;
    var handler = dialog.response.connect ((response) => {
        answer = response;
        loop.quit ();
    });
    dialog.modal = true;
    dialog.present ();
    loop.run ();
    dialog.disconnect (handler);

    return answer;
}

public int run_native_dialog (Gtk.NativeDialog dialog) {
    var loop = new MainLoop ();
    int answer = Gtk.ResponseType.DELETE_EVENT;
    var handler = dialog.response.connect ((response) => {
        answer = response;
        loop.quit ();
    });
    dialog.modal = true;
    dialog.show ();
    loop.run ();
    dialog.disconnect (handler);

    return answer;
}
