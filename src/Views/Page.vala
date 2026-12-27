/*
* Copyright (c) 2009-2013 Yorba Foundation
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

// A view of the library: a scrolling area, a toolbar and the actions that work on what it shows
public abstract class Page : Gtk.Box {
    private const int CONSIDER_CONFIGURE_HALTED_MSEC = 400;
    private const int64 MAX_EMAIL_ATTACH_BYTES = 10 * 1024 * 1024; // typical email limit

    protected Gtk.ActionBar? toolbar = null;
    protected Gtk.Button? show_sidebar_button = null;

    private ViewCollection view;
    private Gtk.Window container = null;
    private Gdk.Rectangle last_position = Gdk.Rectangle ();
    private Gtk.Widget event_source = null;
    private Gtk.EventController[] source_controllers = {};
    private double pointer_x = 0;
    private double pointer_y = 0;
    private Gdk.ModifierType pointer_state = 0;
    private int64 last_configure_ms = 0;
    private bool report_move_finished = false;
    private bool report_resize_finished = false;
    private Point last_down = Point ();
    private bool is_destroyed = false;
    private bool ctrl_pressed = false;
    private bool alt_pressed = false;
    private bool shift_pressed = false;
    private bool super_pressed = false;
    private CursorType last_cursor = CursorType.LEFT_PTR;
    private bool cursor_hidden = false;
    private int cursor_hide_msec = 0;
    private uint last_timeout_id = 0;
    private int cursor_hide_time_cached = 0;
    private bool are_actions_attached = false;
    private OneShotScheduler? update_actions_scheduler = null;
    private ActionGroup? action_group = null;
    private ActionGroup[]? common_action_groups = null;
    private GLib.List<MenuItem> contractor_menu_items;
    private Marble.Contractor contractor = new Marble.Contractor ();
    protected Gtk.Box header_box;
    protected GLib.Settings ui_settings;

    protected MenuItem wallpaper_menuitem;
    protected MenuItem email_menuitem;

    protected Gtk.ScrolledWindow scrolled = new Gtk.ScrolledWindow ();
    protected Gtk.Overlay overlay = new Gtk.Overlay ();

    public bool in_view { get; private set; default = false; }
    public string page_name { get; construct set; }

    protected Page (string page_name) {
        Object (page_name: page_name);
    }

    construct {
        // Need to construct ui_settings before calling init_collect_action_entries ()
        ui_settings = new GLib.Settings (Config.UI_PREFS_SCHEMA_NAME);

        view = new ViewCollection ("ViewCollection for Page %s".printf (page_name));

        last_down = { -1, -1 };

        orientation = Gtk.Orientation.VERTICAL;
        hexpand = true;
        vexpand = true;
        focusable = true;
        scrolled.hexpand = true;
        scrolled.vexpand = true;
        // Tool windows are drawn over the view
        overlay.child = scrolled;
        append (overlay);

        // The keys that open a context menu
        var menu_keys = new Gtk.ShortcutController ();
        menu_keys.add_shortcut (new Gtk.Shortcut (Gtk.ShortcutTrigger.parse_string ("Menu|<Shift>F10"),
                                                  new Gtk.CallbackAction (() => on_context_keypress ())));
        add_controller (menu_keys);

        action_group = new ActionGroup ("page");

        // Collect all Gtk.Actions and add them to the Page's ActionGroup
        ActionEntry[] action_entries = init_collect_action_entries ();
        if (action_entries.length > 0) {
            action_group.add_actions (action_entries);
        }

        // Collect all Gtk.ToggleActionEntries and add them to the ActionGroup
        ToggleActionEntry[] toggle_entries = init_collect_toggle_action_entries ();
        if (toggle_entries.length > 0) {
            action_group.add_toggle_actions (toggle_entries);
        }

        // Collect all Gtk.RadioActionEntries and add them to the ActionGroup
        // (Would use a similar collection scheme as the other calls, but there is a binding
        // problem with Gtk.RadioActionCallback that doesn't allow it to be stored in a struct)
        register_radio_actions (action_group);

        // Get global (common) action groups from the application window
        common_action_groups = AppWindow.get_instance ().get_common_action_groups ();

        contractor_menu_items = new GLib.List<MenuItem> ();
        realize.connect (attach_view_signals);

        wallpaper_menuitem = new MenuItem.with_label (_("Set as Wallpaper")) {
            action_name = "win." + AppWindow.ACTION_SET_WALLPAPER,
            action_target = new Variant.string ("")
        };

        email_menuitem = new MenuItem.with_label (_("Send via Email")) {
            action_name = "win." + AppWindow.ACTION_SEND_EMAIL,
            action_target = new Variant.strv ({""})
        };
    }

    ~Page () {
#if TRACE_DTORS
        debug ("DTOR: Page %s", page_name);
#endif
    }

    protected void populate_contractor_menu (Menu menu) {
        // Remove the actions listed last time
        foreach (var item in contractor_menu_items) {
            menu.remove (item);
        }

        contractor_menu_items = new GLib.List<MenuItem> ();

        var sources = new Gee.ArrayList<MediaSource> ();
        File[] files = {};
        foreach (var source in get_view ().get_selected_sources ()) {
            if (source is MediaSource) {
                sources.add ((MediaSource) source);
                files += ((MediaSource) source).get_file ();
            }
        }

        if (sources.size == 0) {
            return;
        }

        try {
            var entries = contractor.get_entries (files);
            foreach (unowned var entry in entries) {
                var item = contract_item (entry, sources);
                menu.append (item);
                contractor_menu_items.append (item);
            }
        } catch (Error e) {
            warning (e.message);
        }
    }

    private MenuItem contract_item (Marble.ContractorEntry entry, Gee.List<MediaSource> sources) {
        var item = new MenuItem.with_label (entry.name);
        if (entry.children != null) {
            item.submenu = new Menu ();
            foreach (unowned var child in entry.children) {
                item.submenu.append (contract_item (child, sources));
            }
        } else {
            var id = entry.id;
            item.activate.connect (() => run_contract (id, sources));
        }

        return item;
    }

    private void run_contract (string id, Gee.List<MediaSource> sources) {
        try {
            File[] files = {};
            foreach (var source in sources) {
                files += contract_file (source);
            }

            contractor.execute (id, files);
        } catch (Error e) {
            warning (e.message);
        }
    }

    // What an action is given: a photo as it looks now, and anything else as it is
    internal static File contract_file (MediaSource source) throws Error {
        var photo = source as Photo;
        if (photo != null && photo.get_file_format () != PhotoFileFormat.RAW && photo.has_alterations ()) {
            return photo.get_modified_file ();
        }

        return source.get_file ();
    }

    protected void populate_portal_menu_items () {
        wallpaper_menuitem.action_target = new Variant.string ("");
        wallpaper_menuitem.sensitive = false;

        email_menuitem.action_target = new Variant.strv ({""});
        email_menuitem.sensitive = false;

        var sources = get_view ().get_selected_sources_of_type (typeof (Photo));

        if (sources == null) {
            // Selected sources contain no photos
            return;
        }

        if (sources.size == 1) {
            var source = sources.get (0);
            if (source != null) {
                var file = ((Photo) source).get_file ();
                if (file != null) {
                    wallpaper_menuitem.action_target = new Variant.string (file.get_uri ());
                    wallpaper_menuitem.sensitive = true;
                }
            }
        }

        string[] source_uris = {};
        int64 total_bytes = 0;
        for (int i = 0; i < sources.size; i++) {
            var source = sources.get (i);
            if (source != null) {
                var file = ((Photo) source).get_file ();
                if (file != null) {
                    string path = file.get_path ();

                    try {
                        var file_info = file.query_info ("standard::size", FileQueryInfoFlags.NONE);
                        total_bytes += file_info.get_size ();

                        source_uris += path;
                    } catch (Error e) {
                        warning ("Failed to query file info at '%s': %s", path, e.message);
                    }
                }
            }
        }

        if (total_bytes > 0 && total_bytes < MAX_EMAIL_ATTACH_BYTES) {
            email_menuitem.action_target = new Variant.strv (source_uris);
            email_menuitem.sensitive = true;
        }
    }

    // This is called by the page
    // controller when it has removed this page ... pages should override
    // this (or the signal) to clean up
    public virtual signal void destroyed () {
    }

    public virtual void destroy () {
        if (is_destroyed)
            return;

        // untie signals
        detach_event_source ();
        detach_view_signals ();
        view.close ();

        // remove refs to external objects which may be pointing to the Page
        clear_container ();

        // halt any pending callbacks
        if (update_actions_scheduler != null)
            update_actions_scheduler.cancel ();

        stop_cursor_hiding ();
        action_group.clear ();

        is_destroyed = true;
        unparent ();
        destroyed ();

        debug ("Page %s Destroyed", page_name);
    }

    public Gtk.Adjustment get_hadjustment () {
        return scrolled.hadjustment;
    }

    public Gtk.Adjustment get_vadjustment () {
        return scrolled.vadjustment;
    }

    public void set_policy (Gtk.PolicyType horizontal, Gtk.PolicyType vertical) {
        scrolled.set_policy (horizontal, vertical);
    }

    // Whether the pointer is drawing a selection, so nothing should be dragged
    public virtual bool is_drag_selecting () {
        return false;
    }

    public ActionGroup get_action_group () {
        return action_group;
    }

    public ViewCollection get_view () {
        return view;
    }

    public Gtk.Window? get_container () {
        return container;
    }

    public virtual void set_container (Gtk.Window container) {
        assert (this.container == null);

        this.container = container;
    }

    public virtual void clear_container () {
        container = null;
    }

    public void set_event_source (Gtk.Widget event_source) {
        assert (this.event_source == null);

        this.event_source = event_source;
        event_source.focusable = true;

        // interested in mouse button and motion events on the event source
        var click = new Gtk.GestureClick ();
        click.button = 0;
        click.pressed.connect ((gesture, n_press, x, y) => {
            var event = button_event (click, x, y);
            // GTK 3 reported a single press before each double one, which GTK 4 only counts
            if (n_press == 2) {
                event.type = ButtonEventType.DOUBLE_PRESS;
            }

            if (on_button_pressed_internal (event)) {
                click.set_state (Gtk.EventSequenceState.CLAIMED);
            }
        });
        click.released.connect ((gesture, n_press, x, y) => {
            var event = button_event (click, x, y);
            event.type = ButtonEventType.RELEASE;
            on_button_released_internal (event);
        });

        var motion = new Gtk.EventControllerMotion ();
        motion.motion.connect ((controller, x, y) => {
            pointer_x = x;
            pointer_y = y;
            pointer_state = controller.get_current_event_state ();
            on_motion (new MotionEvent (event_source, x, y, pointer_state), (int) x, (int) y, pointer_state);
        });
        motion.leave.connect (() => on_leave_notify_event ());

        var scroll = new Gtk.EventControllerScroll (Gtk.EventControllerScrollFlags.BOTH_AXES);
        scroll.scroll.connect ((dx, dy) => {
            return on_mousewheel_internal (new ScrollEvent (dx, dy, scroll.get_current_event_state ()));
        });

        source_controllers = { click, motion, scroll };
        foreach (var controller in source_controllers) {
            event_source.add_controller (controller);
        }
    }

    private ButtonEvent button_event (Gtk.GestureClick click, double x, double y) {
        // A gesture emitted by the program, as the tests do, has no event to take the button from
        var button = click.get_current_button ();
        var event = new ButtonEvent (event_source, x, y, button != 0 ? button : click.button,
                                     click.get_current_event_state ());
        event.time = click.get_current_event_time ();
        pointer_x = x;
        pointer_y = y;
        pointer_state = event.state;
        return event;
    }

    private void detach_event_source () {
        if (event_source == null)
            return;

        foreach (var controller in source_controllers) {
            event_source.remove_controller (controller);
        }

        source_controllers = {};
        event_source = null;
    }

    public Gtk.Widget? get_event_source () {
        return event_source;
    }

    /* Parameters add ability to have a widget inserted (by the parent) before or after the parents actionbar widgets
     * Otherwise Any widgets packed into the actionbar after getting it from the parent will appear inside the
     * parent's widgets. */
    public Gtk.ActionBar get_toolbar (Gtk.Widget? add_widget = null,
                                      Gtk.PackType position = Gtk.PackType.START) {

        if (toolbar == null) {
            toolbar = new Gtk.ActionBar ();
            toolbar.add_css_class ("bottom-toolbar"); // for elementary theme
            toolbar.valign = Gtk.Align.END;
            toolbar.halign = Gtk.Align.FILL;

            if (add_widget != null && position == Gtk.PackType.START) {
                toolbar.pack_start (add_widget);
            }

            add_toolbar_widgets (toolbar);

            if (add_widget != null && position == Gtk.PackType.END) {
                toolbar.pack_end (add_widget);
            }
        }

        return toolbar;
    }

    protected virtual void add_toolbar_widgets (Gtk.ActionBar toolbar) {
    }

    public virtual Menu? get_page_context_menu () {
        return null;
    }

    public virtual Menu? get_page_sidebar_menu () {
        return null;
    }

    public virtual void switching_from () {
        in_view = false;
        toolbar = null;
    }

    public virtual void switched_to () {
        in_view = true;
        update_modifiers ();
    }

    public virtual void ready () {
    }

    public virtual void switching_to_fullscreen (FullscreenWindow fsw) {
    }

    public virtual void returning_from_fullscreen (FullscreenWindow fsw) {
    }

    public Action? get_action (string name) {
        if (action_group == null)
            return null;

        Action? action = action_group.get_action (name);
        if (action == null)
            action = get_common_action (name, false);

        if (action == null)
            warning ("Page %s: Unable to locate action %s", page_name, name);

        return action;
    }

    public void set_action_sensitive (string name, bool sensitive) {
        Action? action = get_action (name);
        if (action != null)
            action.sensitive = sensitive;
    }

    public void set_action_visible (string name, bool visible) {
        Action? action = get_action (name);
        if (action == null)
            return;

        action.visible = visible;
        action.sensitive = visible;
    }

    public void activate_action (string name) {
        Action? action = get_action (name);
        if (action != null)
            action.activate ();
    }

    public Action? get_common_action (string name, bool log_warning = true) {
        if (common_action_groups == null)
            return null;

        foreach (ActionGroup group in common_action_groups) {
            Action? action = group.get_action (name);
            if (action != null)
                return action;
        }

        if (log_warning)
            warning ("Page %s: Unable to locate common action %s", page_name, name);

        return null;
    }

    public void update_sidebar_action (bool show) {
        if (show_sidebar_button == null)
            return;
        if (!show) {
            show_sidebar_button.child = icon_image (Resources.HIDE_PANE, Gtk.IconSize.LARGE);
            show_sidebar_button.tooltip_text = Resources.UNTOGGLE_METAPANE_TOOLTIP;
        } else {
            show_sidebar_button.child = icon_image (Resources.SHOW_PANE, Gtk.IconSize.LARGE);
            show_sidebar_button.tooltip_text = Resources.TOGGLE_METAPANE_TOOLTIP;
        }
        var app = AppWindow.get_instance () as LibraryWindow;
        app.update_common_toggle_actions ();
    }

    public bool get_ctrl_pressed () {
        return ctrl_pressed;
    }

    public bool get_alt_pressed () {
        return alt_pressed;
    }

    public bool get_shift_pressed () {
        return shift_pressed;
    }

    public bool get_super_pressed () {
        return super_pressed;
    }

    private bool get_modifiers (out bool ctrl, out bool alt, out bool shift, out bool super) {
        var seat = Gdk.Display.get_default ().get_default_seat ();
        var keyboard = seat == null ? null : seat.get_keyboard ();
        if (keyboard == null) {
            ctrl = false;
            alt = false;
            shift = false;
            super = false;

            return false;
        }

        var mask = keyboard.modifier_state;
        ctrl = (mask & Gdk.ModifierType.CONTROL_MASK) != 0;
        alt = (mask & Gdk.ModifierType.ALT_MASK) != 0;
        shift = (mask & Gdk.ModifierType.SHIFT_MASK) != 0;
        super = (mask & Gdk.ModifierType.SUPER_MASK) != 0;

        return true;
    }

    private void update_modifiers () {
        bool ctrl_currently_pressed, alt_currently_pressed, shift_currently_pressed,
             super_currently_pressed;
        if (!get_modifiers (out ctrl_currently_pressed, out alt_currently_pressed,
                            out shift_currently_pressed, out super_currently_pressed)) {
            return;
        }

        if (ctrl_pressed && !ctrl_currently_pressed)
            on_ctrl_released (null);
        else if (!ctrl_pressed && ctrl_currently_pressed)
            on_ctrl_pressed (null);

        if (alt_pressed && !alt_currently_pressed)
            on_alt_released (null);
        else if (!alt_pressed && alt_currently_pressed)
            on_alt_pressed (null);

        if (shift_pressed && !shift_currently_pressed)
            on_shift_released (null);
        else if (!shift_pressed && shift_currently_pressed)
            on_shift_pressed (null);

        if (super_pressed && !super_currently_pressed)
            on_super_released (null);
        else if (!super_pressed && super_currently_pressed)
            on_super_pressed (null);

        ctrl_pressed = ctrl_currently_pressed;
        alt_pressed = alt_currently_pressed;
        shift_pressed = shift_currently_pressed;
        super_pressed = super_currently_pressed;
    }

    public CommandManager get_command_manager () {
        return AppWindow.get_command_manager ();
    }

    public virtual Gtk.Box get_header_buttons () {
        header_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        return header_box;
    }

    // Called from "realize"
    private void attach_view_signals () {
        if (are_actions_attached)
            return;

        // initialize the Gtk.Actions according to current state
        int selected_count = get_view ().get_selected_count ();
        int count = get_view ().get_count ();
        init_actions (selected_count, count);
        update_actions (selected_count, count);

        // monitor state changes to update actions
        get_view ().items_state_changed.connect (on_update_actions);
        get_view ().selection_group_altered.connect (on_update_actions);
        get_view ().items_visibility_changed.connect (on_update_actions);
        get_view ().contents_altered.connect (on_update_actions);

        are_actions_attached = true;
    }

    // Called from destroy ()
    private void detach_view_signals () {
        if (!are_actions_attached)
            return;

        get_view ().items_state_changed.disconnect (on_update_actions);
        get_view ().selection_group_altered.disconnect (on_update_actions);
        get_view ().items_visibility_changed.disconnect (on_update_actions);
        get_view ().contents_altered.disconnect (on_update_actions);

        are_actions_attached = false;
    }

    private void on_update_actions () {
        if (update_actions_scheduler == null) {
            update_actions_scheduler = new OneShotScheduler (
                "Update actions scheduler for %s".printf (page_name),
                on_update_actions_on_idle);
        }

        update_actions_scheduler.at_priority_idle (Priority.LOW);
    }

    private void on_update_actions_on_idle () {
        if (is_destroyed)
            return;

        update_actions (get_view ().get_selected_count (), get_view ().get_count ());
    }

    // This is called during init_ui () to collect all Gtk.ActionEntries for the page.
    protected virtual ActionEntry[] init_collect_action_entries () {
        return new ActionEntry[0];
    }

    // This is called during init_ui () to collect all Gtk.ToggleActionEntries for the page
    protected virtual ToggleActionEntry[] init_collect_toggle_action_entries () {
        return new ToggleActionEntry[0];
    }

    // This is called during init_ui () to collect all Gtk.RadioActionEntries for the page
    protected virtual void register_radio_actions (ActionGroup action_group) {
    }

    // This is called during "map" allowing for Gtk.Actions to be updated at
    // initialization time.
    protected virtual void init_actions (int selected_count, int count) {
    }

    // This is called during "map" and during ViewCollection selection, visibility,
    // and collection content altered events.  This can be used to both initialize Gtk.Actions and
    // update them when selection or visibility has been altered.
    protected virtual void update_actions (int selected_count, int count) {
    }

    // Use this function rather than GDK or GTK's get_pointer, especially if called during a
    // button-down mouse drag (i.e. a window grab).
    //
    // For more information, see: https://bugzilla.gnome.org/show_bug.cgi?id=599937
    public bool get_event_source_pointer (out int x, out int y, out Gdk.ModifierType mask) {
        if (event_source == null) {
            x = 0;
            y = 0;
            mask = 0;

            return false;
        }

        x = (int) pointer_x;
        y = (int) pointer_y;
        mask = pointer_state;

        return true;
    }

    protected virtual bool on_left_click (ButtonEvent event) {
        return false;
    }

    protected virtual bool on_middle_click (ButtonEvent event) {
        return false;
    }

    protected virtual bool on_right_click (ButtonEvent event) {
        return false;
    }

    protected virtual bool on_left_released (ButtonEvent event) {
        return false;
    }

    protected virtual bool on_middle_released (ButtonEvent event) {
        return false;
    }

    protected virtual bool on_right_released (ButtonEvent event) {
        return false;
    }

    private bool on_button_pressed_internal (ButtonEvent event) {
        switch (event.button) {
        case 1:
            if (event_source != null)
                event_source.grab_focus ();

            // stash location of mouse down for drag fixups
            last_down.x = (int) event.x;
            last_down.y = (int) event.y;

            return on_left_click (event);

        case 2:
            return on_middle_click (event);

        case 3:
            return on_right_click (event);

        default:
            return false;
        }
    }

    private bool on_button_released_internal (ButtonEvent event) {
        switch (event.button) {
        case 1:
            // clear when button released, only for drag fixups
            last_down = { -1, -1 };

            return on_left_released (event);

        case 2:
            return on_middle_released (event);

        case 3:
            return on_right_released (event);

        default:
            return false;
        }
    }

    protected virtual bool on_ctrl_pressed (KeyEvent? event) {
        return false;
    }

    protected virtual bool on_ctrl_released (KeyEvent? event) {
        return false;
    }

    protected virtual bool on_alt_pressed (KeyEvent? event) {
        return false;
    }

    protected virtual bool on_alt_released (KeyEvent? event) {
        return false;
    }

    protected virtual bool on_shift_pressed (KeyEvent? event) {
        return false;
    }

    protected virtual bool on_shift_released (KeyEvent? event) {
        return false;
    }

    protected virtual bool on_super_pressed (KeyEvent? event) {
        return false;
    }

    protected virtual bool on_super_released (KeyEvent? event) {
        return false;
    }

    protected virtual bool on_app_key_pressed (KeyEvent event) {
        return false;
    }

    protected virtual bool on_app_key_released (KeyEvent event) {
        return false;
    }

    public bool notify_app_key_pressed (KeyEvent event) {
        switch (Gdk.keyval_name (event.keyval)) {
        case "Control_L":
        case "Control_R":
            if (ctrl_pressed)
                return false;

            ctrl_pressed = true;

            return on_ctrl_pressed (event);

        case "Meta_L":
        case "Meta_R":
        case "Alt_L":
        case "Alt_R":
            if (alt_pressed)
                return false;

            alt_pressed = true;

            return on_alt_pressed (event);

        case "Shift_L":
        case "Shift_R":
            if (shift_pressed)
                return false;

            shift_pressed = true;

            return on_shift_pressed (event);

        case "Super_L":
        case "Super_R":
            if (super_pressed)
                return false;

            super_pressed = true;

            return on_super_pressed (event);
        }

        return on_app_key_pressed (event);
    }

    public bool notify_app_key_released (KeyEvent event) {
        switch (Gdk.keyval_name (event.keyval)) {
        case "Control_L":
        case "Control_R":
            if (!ctrl_pressed)
                return false;

            ctrl_pressed = false;

            return on_ctrl_released (event);

        case "Meta_L":
        case "Meta_R":
        case "Alt_L":
        case "Alt_R":
            if (!alt_pressed)
                return false;

            alt_pressed = false;

            return on_alt_released (event);

        case "Shift_L":
        case "Shift_R":
            if (!shift_pressed)
                return false;

            shift_pressed = false;

            return on_shift_released (event);

        case "Super_L":
        case "Super_R":
            if (!super_pressed)
                return false;

            super_pressed = false;

            return on_super_released (event);
        }

        return on_app_key_released (event);
    }

    /**
     * Returns true if the code parameter matches the keycode of the keyval parameter for
     * any keyboard group or level (in order to allow for non-QWERTY keyboards)
     */
    protected bool match_keycode (uint keyval, uint code) {
        Gdk.KeymapKey[] keys;

        Gdk.Display? default_display = Gdk.Display.get_default ();
        if (default_display == null) {
            warning ("Failed to get default display");
            return false;
        }

        if (default_display.map_keyval (keyval, out keys)) {
            foreach (var key in keys) {
                if (code == key.keycode)
                    return true;
            }
        }
        return false;
    }

    public bool notify_app_focus_in () {
        update_modifiers ();

        return false;
    }

    public bool notify_app_focus_out () {
        return false;
    }

    protected virtual void on_move (Gdk.Rectangle rect) {
    }

    protected virtual void on_move_start (Gdk.Rectangle rect) {
    }

    protected virtual void on_move_finished (Gdk.Rectangle rect) {
    }

    protected virtual void on_resize (Gdk.Rectangle rect) {
    }

    protected virtual void on_resize_start (Gdk.Rectangle rect) {
    }

    protected virtual void on_resize_finished (Gdk.Rectangle rect) {
    }

    protected virtual bool on_configure (Gdk.Rectangle rect) {
        return false;
    }

    // The window, and so the page, has a new size
    public bool notify_configure_event () {
        Gdk.Rectangle rect = Gdk.Rectangle ();
        rect.width = get_width ();
        rect.height = get_height ();

        // special case events, to report when a configure first starts (and appears to end)
        if (last_configure_ms == 0) {
            if (last_position.width != rect.width || last_position.height != rect.height) {
                on_resize_start (rect);
                report_resize_finished = true;
            }

            // need to check more often then the timeout, otherwise it could be up to twice the
            // wait time before it's noticed
            Timeout.add (CONSIDER_CONFIGURE_HALTED_MSEC / 8, check_configure_halted);
        }

        if (last_position.width != rect.width || last_position.height != rect.height)
            on_resize (rect);

        last_position = rect;
        last_configure_ms = now_ms ();

        return on_configure (rect);
    }

    private bool check_configure_halted () {
        if (is_destroyed)
            return false;

        if ((now_ms () - last_configure_ms) < CONSIDER_CONFIGURE_HALTED_MSEC)
            return true;

        if (report_move_finished)
            on_move_finished (last_position);

        if (report_resize_finished)
            on_resize_finished (last_position);

        last_configure_ms = 0;
        report_move_finished = false;
        report_resize_finished = false;

        return false;
    }

    protected virtual bool on_motion (MotionEvent event, int x, int y, Gdk.ModifierType mask) {
        check_cursor_hiding ();

        return false;
    }

    protected virtual bool on_leave_notify_event () {
        return false;
    }

    private double total_dx = 0.0;
    private double total_dy = 0.0;
    private bool on_mousewheel_internal (ScrollEvent event) {
        bool vertical = false;
        bool horizontal = false;
        total_dx += event.dx;
        total_dy += event.dy;
        if (total_dx.abs () > 0.05) {
            horizontal = total_dx > 0 ? on_mousewheel_right (event) : on_mousewheel_left (event);
            total_dx = 0.0;
        }

        if (total_dy.abs () > 0.05) {
            vertical = total_dy > 0 ? on_mousewheel_down (event) : on_mousewheel_up (event);
            total_dy = 0.0;
        }

        return horizontal || vertical;
    }

    protected virtual bool on_mousewheel_up (ScrollEvent event) {
        return false;
    }

    protected virtual bool on_mousewheel_down (ScrollEvent event) {
        return false;
    }

    protected virtual bool on_mousewheel_left (ScrollEvent event) {
        return false;
    }

    protected virtual bool on_mousewheel_right (ScrollEvent event) {
        return false;
    }

    protected virtual bool on_context_keypress () {
        return false;
    }

    protected virtual bool on_context_buttonpress (ButtonEvent event) {
        return false;
    }

    protected virtual bool on_context_invoked () {
        return true;
    }

    protected bool popup_context_menu (Menu? context_menu, ButtonEvent? event = null) {
        if (context_menu == null || !on_context_invoked ())
            return false;

        // The menu is drawn from the actions as they are now, so an update still waiting for an idle moment, such as
        // the one for the photo this click has just selected, is made first
        if (update_actions_scheduler != null && update_actions_scheduler.is_scheduled ()) {
            update_actions_scheduler.cancel ();
            on_update_actions_on_idle ();
        }

        // Opened by the keyboard, at the pointer's last place
        var parent = event == null ? (event_source ?? this) : event.widget;
        context_menu.popup_at (parent, event == null ? pointer_x : event.x, event == null ? pointer_y : event.y);

        return true;
    }

    public void set_cursor_hide_time (int hide_time) {
        cursor_hide_msec = hide_time;
    }

    public void start_cursor_hiding () {
        check_cursor_hiding ();
    }

    public void stop_cursor_hiding () {
        if (last_timeout_id != 0) {
            Source.remove (last_timeout_id);
            last_timeout_id = 0;
        }
    }

    public void suspend_cursor_hiding () {
        cursor_hide_time_cached = cursor_hide_msec;

        if (last_timeout_id != 0) {
            Source.remove (last_timeout_id);
            last_timeout_id = 0;
        }

        cursor_hide_msec = 0;
    }

    public void restore_cursor_hiding () {
        cursor_hide_msec = cursor_hide_time_cached;
        check_cursor_hiding ();
    }

    // Use this method to set the cursor for a page, NOT window.set_cursor(...)
    protected virtual void set_page_cursor (CursorType cursor_type) {
        last_cursor = cursor_type;

        if (!cursor_hidden && event_source != null)
            event_source.set_cursor_from_name (cursor_type.to_name ());
    }

    private void check_cursor_hiding () {
        if (cursor_hidden) {
            cursor_hidden = false;
            set_page_cursor (last_cursor);
        }

        if (cursor_hide_msec != 0) {
            if (last_timeout_id != 0)
                Source.remove (last_timeout_id);
            last_timeout_id = Timeout.add (cursor_hide_msec, on_hide_cursor);
        }
    }

    private bool on_hide_cursor () {
        cursor_hidden = true;

        if (event_source != null)
            event_source.set_cursor_from_name (CursorType.BLANK_CURSOR.to_name ());

        last_timeout_id = 0;
        return false;
    }
}
