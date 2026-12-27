// -*- Mode: vala; indent-tabs-mode: nil; tab-width: 4 -*-
/*-
 * Copyright (c) 2017 elementary LLC. (https://elementary.io)
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 *
 * Authored by: David Hewitt <davidmhewitt@gmail.com>
 */

public class TransitionEffectSelector : Gtk.Box {
    private Gtk.ListBox effect_list_box;
    private GLib.Settings slideshow_settings;
    private TransitionEffectsManager effect_manager;

    construct {
        slideshow_settings = new GLib.Settings (Config.SLIDESHOW_PREFS_SCHEMA_NAME);
        effect_manager = TransitionEffectsManager.get_instance ();

        valign = Gtk.Align.CENTER;
        // the label inside expands, the selector does not
        hexpand = false;

        var selected_effect = effect_manager.get_effect_name (slideshow_settings.get_string ("transition-effect-id"));

        var effect_list_store = new GLib.ListStore (typeof (ListStoreItem));

        foreach (var id in effect_manager.get_effect_ids ()) {
            var name = effect_manager.get_effect_name (id);
            effect_list_store.append (new ListStoreItem (id, name));
        }

        effect_list_store.sort ((a, b) => {
            if (((ListStoreItem)a).id == TransitionEffectsManager.NULL_EFFECT_ID) {
                return -1;
            }

            if (((ListStoreItem)b).id == TransitionEffectsManager.NULL_EFFECT_ID) {
                return 1;
            }

            return ((ListStoreItem)a).name.collate (((ListStoreItem)b).name);
        });

        var effect_label = new Gtk.Label (selected_effect);
        effect_label.hexpand = true;
        effect_label.xalign = 0;

        var button_grid = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        button_grid.valign = Gtk.Align.CENTER;
        button_grid.append (effect_label);
        button_grid.append (icon_image ("pan-down-symbolic", Gtk.IconSize.NORMAL));

        var button = new Gtk.ToggleButton ();
        button.width_request = 175;
        button.add_css_class ("effect-button");
        button.tooltip_text = _("Transition Effect");
        button.child = button_grid;

        var popover = new Gtk.Popover ();
        popover.set_parent (button);

        effect_list_box = new Gtk.ListBox ();
        effect_list_box.bind_model (effect_list_store, (item) => {
            return new LayoutRow (((ListStoreItem)item).name);
        });

        effect_list_box.row_activated.connect ((row) => {
            var item = effect_list_store.get_item (row.get_index ()) as ListStoreItem;
            if (item != null) {
                effect_label.label = item.name;
                slideshow_settings.set_string ("transition-effect-id", item.id);
            }

            popover.popdown ();
        });

        var layout_scrolled = new Gtk.ScrolledWindow ();
        layout_scrolled.hscrollbar_policy = Gtk.PolicyType.NEVER;
        layout_scrolled.hexpand = true;
        layout_scrolled.vexpand = true;
        layout_scrolled.margin_top = layout_scrolled.margin_bottom = 3;
        layout_scrolled.child = effect_list_box;

        popover.height_request = 300;
        popover.width_request = 200;
        popover.closed.connect (() => {
            AppWindow.get_fullscreen ().auto_dismiss_toolbar = true;
            button.active = false;
        });

        popover.position = Gtk.PositionType.TOP;
        popover.child = layout_scrolled;

        button.toggled.connect (() => {
            if (button.active) {
                popover.popup ();
                AppWindow.get_fullscreen ().auto_dismiss_toolbar = false;
            } else {
                popover.popdown ();
            }
        });

        append (button);
    }

    private class ListStoreItem : Object {
        public string id;
        public string name;

        public ListStoreItem (string id, string name) {
            this.id = id;
            this.name = name;
        }
    }

    private class LayoutRow : Gtk.ListBoxRow {
        public LayoutRow (string name) {
            var label = new Gtk.Label (name);
            label.xalign = 0;
            child = label;
            add_css_class ("menuitem");
        }
    }
}
