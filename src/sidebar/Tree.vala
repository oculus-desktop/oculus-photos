/*
* Copyright (c) 2018 elementary, Inc. (https://elementary.io)
*               2011-2013 Yorba Foundation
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

// Drag content of media dragged within the app: the source IDs, as serialize_media_sources () writes them
public class Sidebar.MediaDrag : Object {
    public string source_ids;
}

// Drag content of a tag dragged within the sidebar
public class Sidebar.TagDrag : Object {
    public string path;

    public TagDrag (string path) {
        this.path = path;
    }
}

public class Sidebar.Tree : Marble.SourceList {
    // Only one ExternalDropHandler can be registered with the Tree; it takes files dropped from other apps. The
    // action is COPY, LINK or ASK, after the modifier keys held at the drop. It is called once the drop is over, so
    // it may run a dialog.
    public delegate void ExternalDropHandler (Sidebar.Entry? entry, string[] uris, Gdk.DragAction action);

    // The item standing for an entry. Without an entry it is the top of the list, or the hidden child which keeps
    // a category with nothing in it on screen.
    private class Node : Marble.SourceList.ExpandableItem, Marble.SourceListSortable {
        public Sidebar.Entry? entry = null;
        public int order = 0;
        public bool is_category = false;
        public Icon? main_icon = null;
        public Icon? open_icon = null;
        public Icon? closed_icon = null;

        public bool has_entries () {
            return n_children > (is_category ? 1 : 0);
        }

        // Follows a change of the children or of the expansion
        public void update () {
            if (!has_entries ()) {
                expanded = false;
            }

            if (is_category) {
                collapsible = has_entries ();
            }

            update_icon ();
        }

        public void update_icon () {
            Icon? current = main_icon;
            if (has_entries ()) {
                current = (expanded ? open_icon : closed_icon) ?? main_icon;
            }

            icon = current;
        }

        public override void toggled () {
            if (!expanded) {
                // What is inside closes with it
                foreach (var child in children) {
                    ((Node) child).expanded = false;
                }
            }

            update_icon ();
        }

        public override void edited (string new_name) {
            var renameable = entry as Sidebar.RenameableEntry;
            if (renameable != null) {
                renameable.rename (new_name);
            }
        }

        public bool allow_dnd_sorting () {
            return false;
        }

        public int compare (Marble.SourceList.Item a, Marble.SourceList.Item b) {
            return ((Node) a).order - ((Node) b).order;
        }
    }

    private const string STYLESHEET = """
        /* The rows keep their height */
        .sidebar-tree .navigation-sidebar > row > box {
            padding-top: 3px;
            padding-bottom: 3px;
        }

        /* Grey, and in the accent colour while the sidebar has the keyboard */
        .sidebar-tree .navigation-sidebar > row:selected > box,
        .sidebar-tree .navigation-sidebar > row.highlighted > box {
            background-color: color-mix(in srgb, var(--fg-color) 13%, transparent);
            color: inherit;
        }

        .sidebar-tree .navigation-sidebar:focus-within > row:selected > box,
        .sidebar-tree .navigation-sidebar:focus-within > row.highlighted > box {
            background-color: var(--selected-bg-color);
            color: var(--selected-fg-color);
        }
    """;

    private const int SPRING_OPEN_MSEC = 500;
    private const int AUTOSCROLL_MSEC = 50;
    private const int AUTOSCROLL_MARGIN = 24;
    private const int AUTOSCROLL_STEP = 8;

    private static bool style_added = false;

    private unowned ExternalDropHandler drop_handler;
    private Node top;
    private Gtk.ListView list_view;
    private Gtk.DropTarget drop_target;
    private Gee.HashMap<Sidebar.Entry, Node> entry_map = new Gee.HashMap<Sidebar.Entry, Node> ();
    private Gee.HashMap<Sidebar.Branch, int> branches = new Gee.HashMap<Sidebar.Branch, int> ();
    // The row widgets on screen
    private Gee.HashMap<Gtk.Widget, Node> bound = new Gee.HashMap<Gtk.Widget, Node> ();
    private Sidebar.Entry? selected_entry = null;
    // The selected category: the list cannot select one itself, so its row is marked
    private Node? highlighted = null;
    private bool setting_selection = false;
    private bool arrow_pressed = false;
    private int editing_disabled = 0;
    private Menu? default_context_menu = null;

    private Gtk.Widget? drag_row = null;
    private double drag_x = 0;
    private double drag_y = 0;
    private Gtk.Widget? drop_row = null;
    private uint spring_id = 0;
    private uint scroll_id = 0;
    private int scroll_step = 0;

    public signal void entry_selected (Sidebar.SelectableEntry selectable);

    public signal void selected_entry_removed (Sidebar.SelectableEntry removed);

    public signal void branch_added (Sidebar.Branch branch);

    public signal void branch_removed (Sidebar.Branch branch);

    public signal void branch_shown (Sidebar.Branch branch, bool shown);

    public signal void page_created (Sidebar.PageRepresentative entry, Page page);

    public signal void destroying_page (Sidebar.PageRepresentative entry, Page page);

    public Tree (ExternalDropHandler drop_handler) {
        base ();

        this.drop_handler = drop_handler;

        top = new Node ();
        root = top;

        add_style ();
        add_css_class ("sidebar-tree");

        // The list and its factory belong to Marble.SourceList; they are needed to tell which entry a row shows
        list_view = (Gtk.ListView) ((Gtk.ScrolledWindow) ((Gtk.Widget) this).get_first_child ()).child;
        var factory = (Gtk.SignalListItemFactory) list_view.factory;
        factory.bind.connect_after (on_row_bound);
        factory.unbind.connect_after (on_row_unbound);

        item_selected.connect (on_item_selected);

        var click = new Gtk.GestureClick () {
            button = 0,
            propagation_phase = Gtk.PropagationPhase.CAPTURE
        };
        click.pressed.connect (on_row_pressed);
        add_controller (click);

        var key = new Gtk.EventControllerKey () {
            propagation_phase = Gtk.PropagationPhase.CAPTURE
        };
        key.key_pressed.connect (on_tree_key_pressed);
        add_controller (key);

        var drag_source = new Gtk.DragSource () {
            actions = Gdk.DragAction.COPY,
            propagation_phase = Gtk.PropagationPhase.CAPTURE
        };
        drag_source.prepare.connect (on_drag_prepare);
        drag_source.drag_begin.connect (on_drag_begin);
        add_controller (drag_source);

        drop_target = new Gtk.DropTarget (Type.INVALID, Gdk.DragAction.COPY | Gdk.DragAction.MOVE
                                          | Gdk.DragAction.LINK | Gdk.DragAction.ASK);
        drop_target.set_gtypes ({ typeof (Sidebar.MediaDrag), typeof (Sidebar.TagDrag), typeof (Gdk.FileList) });
        drop_target.enter.connect (on_drop_motion);
        drop_target.motion.connect (on_drop_motion);
        drop_target.leave.connect (end_drop_feedback);
        drop_target.drop.connect (on_drop);
        add_controller (drop_target);
    }

    private static void add_style () {
        if (style_added) {
            return;
        }

        var provider = new Gtk.CssProvider ();
        provider.load_from_string (STYLESHEET);
        Gtk.StyleContext.add_provider_for_display (Gdk.Display.get_default (), provider,
                                                   Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
        style_added = true;
    }

    // Rows

    private void on_row_bound (Object object) {
        var list_item = (Gtk.ListItem) object;
        Value value = Value (typeof (Marble.SourceList.Item));
        list_item.item.get_property ("item", ref value);
        var node = value.get_object () as Node;
        if (node == null) {
            return;
        }

        bound.set (list_item.child, node);
        update_highlight (list_item.child);

        var row = list_item.child.get_parent ();
        if (row != null && !row.get_data<bool> ("sidebar-focus")) {
            row.set_data<bool> ("sidebar-focus", true);
            var focus = new Gtk.EventControllerFocus ();
            focus.enter.connect (on_row_focused);
            row.add_controller (focus);
        }
    }

    private void on_row_unbound (Object object) {
        var child = ((Gtk.ListItem) object).child;
        bound.unset (child);

        var row = child.get_parent ();
        if (row != null) {
            row.remove_css_class ("highlighted");
            row.unset_state_flags (Gtk.StateFlags.DROP_ACTIVE);
        }
    }

    private void update_highlight (Gtk.Widget child) {
        var row = child.get_parent ();
        if (row == null) {
            return;
        }

        if (highlighted != null && bound.get (child) == highlighted) {
            row.add_css_class ("highlighted");
        } else {
            row.remove_css_class ("highlighted");
        }
    }

    private void update_highlights () {
        foreach (var child in bound.keys) {
            update_highlight (child);
        }
    }

    // The content of the row at a point of the tree, and the widget there
    private Gtk.Widget? row_at (double x, double y, out Gtk.Widget? picked = null) {
        picked = pick (x, y, Gtk.PickFlags.DEFAULT);
        for (var widget = picked; widget != null && widget != this; widget = widget.get_parent ()) {
            if (widget.get_parent () == list_view) {
                var child = widget.get_first_child ();
                return (child != null && bound.has_key (child)) ? child : null;
            }
        }

        return null;
    }

    private Gtk.Widget? widget_for_node (Node node) {
        foreach (var child in bound.keys) {
            if (bound.get (child) == node) {
                return child;
            }
        }

        return null;
    }

    private Node? get_node (Sidebar.Entry entry) {
        Node? node = entry_map.get (entry);
        if (node == null) {
            warning ("Entry %s not found in sidebar", entry.to_string ());
        }

        return node;
    }

    // Selection

    // Selects without announcing it
    private void select_node (Node node) {
        selected_entry = node.entry;
        highlighted = node.is_category ? node : null;

        setting_selection = true;
        selected = node.is_category ? null : node;
        setting_selection = false;

        update_highlights ();
    }

    // The user picked a category
    private void select_category (Node node) {
        var selectable = node.entry as Sidebar.SelectableEntry;
        if (selectable != null) {
            select_node (node);
            entry_selected (selectable);
        }
    }

    private void on_item_selected (Marble.SourceList.Item? item) {
        var node = item as Node;
        if (setting_selection || node == null) {
            return;
        }

        selected_entry = node.entry;
        highlighted = null;
        update_highlights ();

        var selectable = node.entry as Sidebar.SelectableEntry;
        if (selectable != null) {
            entry_selected (selectable);
        }
    }

    // Moving onto a category with the arrow keys selects it
    private void on_row_focused (Gtk.EventControllerFocus focus) {
        if (!arrow_pressed) {
            return;
        }

        var child = focus.get_widget ().get_first_child ();
        Node? node = child != null ? bound.get (child) : null;
        if (node != null && node.is_category && node.entry != selected_entry) {
            select_category (node);
        }
    }

    // Note that this method will result in the "entry-selected" signal to fire if mask_signal
    // is set to false.
    public bool place_cursor (Sidebar.Entry entry, bool mask_signal) {
        if (!expand_to_entry (entry)) {
            return false;
        }

        Node? node = get_node (entry);
        if (node == null) {
            return false;
        }

        var selectable = entry as Sidebar.SelectableEntry;
        if (selectable != null) {
            select_node (node);
            if (!mask_signal) {
                entry_selected (selectable);
            }
        }

        return scroll_to_entry (entry);
    }

    public bool is_selected (Sidebar.Entry entry) {
        return selected_entry == entry;
    }

    public bool is_any_selected () {
        return selected_entry != null;
    }

    // Whether the keyboard is on the list itself, rather than elsewhere or in a name being edited
    public bool has_keyboard_focus () {
        var window = get_ancestor (typeof (Gtk.Window)) as Gtk.Window;
        Gtk.Widget? focus = window != null ? window.get_focus () : null;

        return !editing && focus != null && (focus == list_view || focus.is_ancestor (list_view));
    }

    // Expansion

    private void expand_node (Node node) {
        for (var current = node; current != null && current != top; current = (Node) current.parent) {
            if (current.has_entries ()) {
                current.expanded = true;
            }
        }
    }

    private void toggle_node (Node node) {
        if (node.has_entries () && node.collapsible) {
            node.expanded = !node.expanded;
        }
    }

    public bool expand_to_entry (Sidebar.Entry entry) {
        Node? node = get_node (entry);
        if (node == null) {
            return false;
        }

        expand_node (node);

        return true;
    }

    public void expand_to_first_child (Sidebar.Entry entry) {
        Node? node = get_node (entry);
        if (node == null) {
            return;
        }

        while (node.has_entries ()) {
            Node? first = null;
            foreach (var item in node.children) {
                var child = (Node) item;
                if (child.entry != null && (first == null || child.order < first.order)) {
                    first = child;
                }
            }

            node = first;
        }

        expand_node (node);
    }

    public bool scroll_to_entry (Sidebar.Entry entry) {
        Node? node = get_node (entry);
        if (node == null) {
            return false;
        }

        scroll_to_item (node, false);

        return true;
    }

    // Branches

    public void graft (Sidebar.Branch branch, int position) requires (position >= 0) {
        assert (!branches.has_key (branch));

        branches.set (branch, position);

        if (branch.get_show_branch ()) {
            associate_branch (branch);

            if (branch.is_startup_expand_to_first_child ()) {
                expand_to_first_child (branch.get_root ());
            }

            if (branch.is_startup_open_grouping ()) {
                expand_to_entry (branch.get_root ());
            }
        }

        branch.entry_added.connect (on_branch_entry_added);
        branch.entry_removed.connect (on_branch_entry_removed);
        branch.entry_moved.connect (on_branch_entry_moved);
        branch.entry_reparented.connect (on_branch_entry_reparented);
        branch.children_reordered.connect (on_branch_children_reordered);
        branch.show_branch.connect (on_show_branch);

        branch_added (branch);
    }

    public void prune (Sidebar.Branch branch) {
        assert (branches.has_key (branch));

        if (entry_map.has_key (branch.get_root ())) {
            disassociate_branch (branch);
        }

        branch.entry_added.disconnect (on_branch_entry_added);
        branch.entry_removed.disconnect (on_branch_entry_removed);
        branch.entry_moved.disconnect (on_branch_entry_moved);
        branch.entry_reparented.disconnect (on_branch_entry_reparented);
        branch.children_reordered.disconnect (on_branch_children_reordered);
        branch.show_branch.disconnect (on_show_branch);

        bool removed = branches.unset (branch);
        assert (removed);

        branch_removed (branch);
    }

    // Puts a known branch into the list
    private void associate_branch (Sidebar.Branch branch) {
        assert (branches.has_key (branch));

        var node = create_node (branch.get_root (), true);
        node.order = branches.get (branch);

        // mirror the branch's initial contents from below the root down, let the signals handle
        // future work
        associate_children (branch, node);
        node.update ();
        top.add (node);
    }

    private void associate_children (Sidebar.Branch branch, Node parent) {
        Gee.List<Sidebar.Entry>? children = branch.get_children (parent.entry);
        if (children == null) {
            return;
        }

        int order = 0;
        foreach (Sidebar.Entry entry in children) {
            var node = create_node (entry, false);
            node.order = order++;
            associate_children (branch, node);
            node.update ();
            parent.add (node);
        }

        parent.update ();
    }

    private Node create_node (Sidebar.Entry entry, bool is_category) {
        assert (!entry_map.has_key (entry));

        var node = new Node () {
            entry = entry,
            is_category = is_category,
            name = entry.get_sidebar_name (),
            tooltip = guarded_markup_escape_text (entry.get_sidebar_tooltip ()),
            selectable = entry is Sidebar.SelectableEntry,
            editable = entry is Sidebar.RenameableEntry && editing_disabled == 0,
            main_icon = entry.get_sidebar_icon ()
        };

        var expandable = entry as Sidebar.ExpandableEntry;
        if (expandable != null) {
            node.open_icon = expandable.get_sidebar_open_icon ();
            node.closed_icon = expandable.get_sidebar_closed_icon ();
        }

        if (is_category) {
            node.add (new Node () {
                order = int.MAX
            });
            set_filter_func (is_entry_item, false);
        }

        node.update ();
        entry_map.set (entry, node);

        entry.sidebar_tooltip_changed.connect (on_sidebar_tooltip_changed);
        entry.sidebar_icon_changed.connect (on_sidebar_icon_changed);

        var pageable = entry as Sidebar.PageRepresentative;
        if (pageable != null) {
            pageable.page_created.connect (on_sidebar_page_created);
            pageable.destroying_page.connect (on_sidebar_destroying_page);
        }

        var renameable = entry as Sidebar.RenameableEntry;
        if (renameable != null) {
            renameable.sidebar_name_changed.connect (on_sidebar_name_changed);
        }

        if (expandable != null) {
            expandable.sidebar_open_closed_icons_changed.connect (on_sidebar_open_closed_icons_changed);
        }

        entry.grafted (this);

        return node;
    }

    private static bool is_entry_item (Marble.SourceList.Item item) {
        return ((Node) item).entry != null;
    }

    private bool is_within (Sidebar.Entry? entry, Node ancestor) {
        Node? node = entry != null ? entry_map.get (entry) : null;
        for (var current = node; current != null; current = (Node) current.parent) {
            if (current == ancestor) {
                return true;
            }
        }

        return false;
    }

    private void disassociate_branch (Sidebar.Branch branch) {
        Node? node = get_node (branch.get_root ());
        assert (node != null);

        remove_node (node);
    }

    // Takes an entry and what is under it out of the list, then says so if the selection was in there
    private void remove_node (Node node) {
        Sidebar.SelectableEntry? removed = null;
        if (is_within (selected_entry, node)) {
            removed = selected_entry as Sidebar.SelectableEntry;
            selected_entry = null;
            highlighted = null;
        }

        var parent = (Node) node.parent;
        disassociate (node);
        if (parent != top) {
            parent.update ();
        }

        if (removed != null) {
            update_highlights ();
            selected_entry_removed (removed);
        }
    }

    private void disassociate (Node node) {
        foreach (var item in node.children) {
            var child = (Node) item;
            if (child.entry != null) {
                disassociate (child);
            }
        }

        node.parent.remove (node);

        Sidebar.Entry entry = node.entry;
        entry.pruned (this);

        entry.sidebar_tooltip_changed.disconnect (on_sidebar_tooltip_changed);
        entry.sidebar_icon_changed.disconnect (on_sidebar_icon_changed);

        var pageable = entry as Sidebar.PageRepresentative;
        if (pageable != null) {
            pageable.page_created.disconnect (on_sidebar_page_created);
            pageable.destroying_page.disconnect (on_sidebar_destroying_page);
        }

        var renameable = entry as Sidebar.RenameableEntry;
        if (renameable != null) {
            renameable.sidebar_name_changed.disconnect (on_sidebar_name_changed);
        }

        var expandable = entry as Sidebar.ExpandableEntry;
        if (expandable != null) {
            expandable.sidebar_open_closed_icons_changed.disconnect (on_sidebar_open_closed_icons_changed);
        }

        bool removed = entry_map.unset (entry);
        assert (removed);
    }

    // Numbers the items under a parent in the order the branch has their entries
    private void sync_order (Sidebar.Branch branch, Node parent) {
        Gee.List<Sidebar.Entry>? children = branch.get_children (parent.entry);
        if (children == null) {
            return;
        }

        int order = 0;
        foreach (Sidebar.Entry entry in children) {
            Node? node = entry_map.get (entry);
            if (node != null) {
                node.order = order;
            }

            order++;
        }
    }

    private void on_branch_entry_added (Sidebar.Branch branch, Sidebar.Entry entry) {
        Sidebar.Entry? parent_entry = branch.get_parent (entry);
        assert (parent_entry != null);

        Node? parent = get_node (parent_entry);
        assert (parent != null);

        var node = create_node (entry, false);
        associate_children (branch, node);
        sync_order (branch, parent);
        parent.add (node);
        parent.update ();

        if (branch.is_auto_open_on_new_child ()) {
            expand_to_entry (entry);
        }
    }

    private void on_branch_entry_removed (Sidebar.Branch branch, Sidebar.Entry entry) {
        Node? node = get_node (entry);
        assert (node != null);
        assert (!node.is_category);

        remove_node (node);
    }

    private void on_branch_entry_moved (Sidebar.Branch branch, Sidebar.Entry entry) {
        Node? node = get_node (entry);
        assert (node != null);

        sync_order (branch, (Node) node.parent);
        refilter ();
    }

    private void on_branch_entry_reparented (Sidebar.Branch branch, Sidebar.Entry entry,
            Sidebar.Entry old_parent) {
        Node? node = get_node (entry);
        assert (node != null);
        assert (!node.is_category);

        bool selected_within = is_within (selected_entry, node);

        var previous = (Node) node.parent;
        previous.remove (node);
        previous.update ();

        Sidebar.Entry? parent_entry = branch.get_parent (entry);
        assert (parent_entry != null);

        Node? parent = get_node (parent_entry);
        assert (parent != null);

        sync_order (branch, parent);
        parent.add (node);
        parent.update ();

        if (selected_within) {
            place_cursor (selected_entry, true);
        }
    }

    private void on_branch_children_reordered (Sidebar.Branch branch, Sidebar.Entry entry) {
        Node? node = get_node (entry);
        assert (node != null);

        sync_order (branch, node);
        refilter ();
    }

    private void on_show_branch (Sidebar.Branch branch, bool shown) {
        if (shown) {
            associate_branch (branch);
        } else {
            disassociate_branch (branch);
        }

        branch_shown (branch, shown);
    }

    private void on_sidebar_tooltip_changed (Sidebar.Entry entry, string? tooltip) {
        Node? node = get_node (entry);
        assert (node != null);

        node.tooltip = guarded_markup_escape_text (tooltip);
    }

    private void on_sidebar_icon_changed (Sidebar.Entry entry, Icon? icon) {
        Node? node = get_node (entry);
        assert (node != null);

        node.main_icon = icon;
        node.update_icon ();
    }

    private void on_sidebar_page_created (Sidebar.PageRepresentative entry, Page page) {
        page_created (entry, page);
    }

    private void on_sidebar_destroying_page (Sidebar.PageRepresentative entry, Page page) {
        destroying_page (entry, page);
    }

    private void on_sidebar_open_closed_icons_changed (Sidebar.ExpandableEntry entry, Icon? open,
            Icon? closed) {
        Node? node = get_node (entry);
        assert (node != null);

        node.open_icon = open;
        node.closed_icon = closed;
        node.update_icon ();
    }

    private void on_sidebar_name_changed (Sidebar.RenameableEntry entry, string name) {
        Node? node = get_node (entry);
        assert (node != null);

        node.name = name;
    }

    // Pointer

    private void on_row_pressed (Gtk.GestureClick gesture, int n_press, double x, double y) {
        Gtk.Widget? picked;
        var child = row_at (x, y, out picked);

        // A name being edited keeps its own clicks
        if (editing && picked != null && (picked is Gtk.Text || picked.get_ancestor (typeof (Gtk.Entry)) != null)) {
            return;
        }

        Node? node = child != null ? bound.get (child) : null;
        uint button = gesture.get_current_button ();

        if (button == Gdk.BUTTON_SECONDARY) {
            gesture.set_state (Gtk.EventSequenceState.CLAIMED);
            if (node != null) {
                popup_context_menu (node, x, y);
            } else {
                popup_default_context_menu (x, y);
            }

            return;
        }

        if (button != Gdk.BUTTON_PRIMARY || node == null) {
            return;
        }

        if (node.is_category) {
            // Marble.SourceList opens and closes a category; one with a page is selected instead, and only its
            // expander does that
            if (node.entry is Sidebar.SelectableEntry && picked != child.get_last_child ()) {
                gesture.set_state (Gtk.EventSequenceState.CLAIMED);
                child.get_parent ().grab_focus ();
                if (n_press == 1) {
                    select_category (node);
                } else if (n_press == 2) {
                    toggle_node (node);
                }
            }

            return;
        }

        // The expander deals with its own clicks
        if (node.has_entries () && picked == child.get_first_child ().get_next_sibling ()) {
            return;
        }

        if (node.entry == selected_entry) {
            // Never unselect
            if ((gesture.get_current_event_state () & Gdk.ModifierType.CONTROL_MASK) != 0) {
                gesture.set_state (Gtk.EventSequenceState.CLAIMED);
            }

            // Clicking the selected entry again goes back to its page
            var selectable = node.entry as Sidebar.SelectableEntry;
            if (n_press == 1 && selectable != null) {
                entry_selected (selectable);
            }
        }

        if (n_press == 2) {
            toggle_node (node);
        }
    }

    // Menus

    private bool popup_context_menu (Node node, double x, double y) {
        var contextable = node.entry as Sidebar.Contextable;
        if (contextable == null) {
            return false;
        }

        // First select the sidebar item so that its context menu will be available.
        var selectable = node.entry as Sidebar.SelectableEntry;
        if (selectable != null) {
            entry_selected (selectable);
        }

        Menu? context_menu = contextable.get_sidebar_context_menu (new ButtonEvent (this, x, y, 3));
        if (context_menu == null) {
            return false;
        }

        context_menu.popup_at (this, x, y);

        return true;
    }

    private void popup_default_context_menu (double x, double y) {
        if (default_context_menu == null) {
            default_context_menu = new Menu ();

            var new_search_menu_item = new MenuItem.with_mnemonic (_("New Smart Album…"));
            new_search_menu_item.activate.connect (() => on_new_search ());

            var new_tag_menu_item = new MenuItem.with_mnemonic (_("New _Tag…"));
            new_tag_menu_item.activate.connect (() => on_new_tag ());

            default_context_menu.add (new_search_menu_item);
            default_context_menu.add (new_tag_menu_item);
        }

        default_context_menu.popup_at (this, x, y);
    }

    private bool popup_menu_of_selected () {
        Node? node = selected_entry != null ? entry_map.get (selected_entry) : null;
        if (node == null) {
            return false;
        }

        scroll_to_entry (node.entry);

        double x = 0;
        double y = 0;
        var child = widget_for_node (node);
        if (child != null) {
            Graphene.Point middle = { child.get_width () / 2.0f, child.get_height () / 2.0f };
            Graphene.Point point;
            if (child.compute_point (this, middle, out point)) {
                x = point.x;
                y = point.y;
            }
        }

        return popup_context_menu (node, x, y);
    }

    // Keyboard

    private bool on_tree_key_pressed (uint keyval, uint keycode, Gdk.ModifierType state) {
        if (editing) {
            return false;
        }

        if (keyval == Gdk.Key.Up || keyval == Gdk.Key.Down) {
            arrow_pressed = true;
            Idle.add (() => {
                arrow_pressed = false;
                return Source.REMOVE;
            }, Priority.LOW);

            return false;
        }

        if (keyval == Gdk.Key.Menu || (keyval == Gdk.Key.F10 && (state & Gdk.ModifierType.SHIFT_MASK) != 0)) {
            return popup_menu_of_selected ();
        }

        return key_press_event (new KeyEvent (keyval, keycode, state));
    }

    public bool is_keypress_interpreted (KeyEvent event) {
        switch (Gdk.keyval_name (event.keyval)) {
        case "F2":
        case "Delete":
        case "Return":
        case "KP_Enter":
            return true;

        default:
            return false;
        }
    }

    public bool key_press_event (KeyEvent event) {
        if (editing) {
            return false;
        }

        Node? node = selected_entry != null ? entry_map.get (selected_entry) : null;

        switch (Gdk.keyval_name (event.keyval)) {
        case "Return":
        case "KP_Enter":
            if (node != null) {
                toggle_node (node);
            }

            return true;

        case "F2":
            return rename_in_place ();

        case "Delete":
            var destroyable = selected_entry as Sidebar.DestroyableEntry;
            if (destroyable == null) {
                return false;
            }

            destroyable.destroy_source ();

            return true;
        }

        return false;
    }

    // Renaming

    public void disable_editing () {
        if (editing_disabled++ == 0) {
            stop_editing ();
            update_editable ();
        }
    }

    public void enable_editing () {
        if (editing_disabled > 0 && --editing_disabled == 0) {
            update_editable ();
        }
    }

    private void update_editable () {
        foreach (var node in entry_map.values) {
            node.editable = node.entry is Sidebar.RenameableEntry && editing_disabled == 0;
        }
    }

    public bool rename_entry_in_place (Sidebar.Entry entry) {
        if (!expand_to_entry (entry)) {
            return false;
        }

        if (!place_cursor (entry, false)) {
            return false;
        }

        return rename_in_place ();
    }

    private bool rename_in_place () {
        Node? node = selected_entry != null ? entry_map.get (selected_entry) : null;
        if (node == null || !node.editable) {
            return false;
        }

        // Once a menu that asked for it has closed and given the focus back
        Idle.add (() => {
            if (has_item (node) && node.editable) {
                start_editing_item (node);
            }

            return Source.REMOVE;
        }, Priority.LOW);

        return true;
    }

    // Dragging from the sidebar

    private Gdk.ContentProvider? on_drag_prepare (double x, double y) {
        var child = row_at (x, y);
        if (child == null) {
            return null;
        }

        var source = bound.get (child).entry as Sidebar.InternalDragSourceEntry;
        if (source == null) {
            return null;
        }

        drag_row = child;
        Graphene.Point from = { (float) x, (float) y };
        Graphene.Point point;
        if (compute_point (child, from, out point)) {
            drag_x = point.x;
            drag_y = point.y;
        }

        return source.prepare_drag_content ();
    }

    private void on_drag_begin (Gtk.DragSource source, Gdk.Drag drag) {
        if (drag_row != null) {
            source.set_icon (new Gtk.WidgetPaintable (drag_row), (int) drag_x, (int) drag_y);
            drag_row = null;
        }
    }

    // Dropping onto the sidebar

    private Gdk.DragAction on_drop_motion (Gtk.DropTarget target, double x, double y) {
        Gdk.Drop? drop = target.get_current_drop ();
        if (drop == null) {
            return 0;
        }

        var child = row_at (x, y);
        set_drop_row (child);
        set_autoscroll (y);

        // An internal drop needs a row to land on
        if (drop.drag != null && child == null) {
            return 0;
        }

        // Never MOVE: the source would delete what it gave
        if ((drop.actions & Gdk.DragAction.COPY) != 0) {
            return Gdk.DragAction.COPY;
        }

        return drop.actions & Gdk.DragAction.LINK;
    }

    // Highlights the row under the drag, and opens it if the drag stays there
    private void set_drop_row (Gtk.Widget? child) {
        var row = child != null ? child.get_parent () : null;
        if (row == drop_row) {
            return;
        }

        if (drop_row != null) {
            drop_row.unset_state_flags (Gtk.StateFlags.DROP_ACTIVE);
        }

        if (spring_id != 0) {
            Source.remove (spring_id);
            spring_id = 0;
        }

        drop_row = row;
        if (drop_row != null) {
            drop_row.set_state_flags (Gtk.StateFlags.DROP_ACTIVE, false);
            spring_id = Timeout.add (SPRING_OPEN_MSEC, spring_open);
        }
    }

    private bool spring_open () {
        spring_id = 0;

        var child = drop_row != null ? drop_row.get_first_child () : null;
        Node? node = child != null ? bound.get (child) : null;
        if (node != null && node.has_entries ()) {
            node.expanded = true;
        }

        return Source.REMOVE;
    }

    private void set_autoscroll (double y) {
        scroll_step = 0;
        if (y < AUTOSCROLL_MARGIN) {
            scroll_step = -AUTOSCROLL_STEP;
        } else if (y > get_height () - AUTOSCROLL_MARGIN) {
            scroll_step = AUTOSCROLL_STEP;
        }

        if (scroll_step != 0 && scroll_id == 0) {
            scroll_id = Timeout.add (AUTOSCROLL_MSEC, autoscroll);
        }
    }

    private bool autoscroll () {
        if (scroll_step == 0) {
            scroll_id = 0;
            return Source.REMOVE;
        }

        vadjustment.value += scroll_step;

        return Source.CONTINUE;
    }

    private void end_drop_feedback () {
        set_drop_row (null);
        scroll_step = 0;
    }

    private bool on_drop (Gtk.DropTarget target, Value value, double x, double y) {
        var child = row_at (x, y);
        Node? node = child != null ? bound.get (child) : null;
        Sidebar.Entry? entry = node != null ? node.entry : null;
        Gdk.Drop? drop = target.get_current_drop ();

        end_drop_feedback ();

        // Files from another app
        if (drop != null && drop.drag == null) {
            if (!value.holds (typeof (Gdk.FileList))) {
                return false;
            }

            string[] uris = {};
            foreach (var file in ((Gdk.FileList) value.get_boxed ()).get_files ()) {
                uris += file.get_uri ();
            }

            deliver_external_drop (entry, uris, get_drop_action ());

            return true;
        }

        // An internal drop only applies to DropTargetEntry's
        var targetable = entry as Sidebar.InternalDropTargetEntry;
        if (targetable == null) {
            return false;
        }

        if (value.holds (typeof (Sidebar.TagDrag))) {
            return targetable.internal_drop_received_arbitrary ((Sidebar.TagDrag) value.get_object ());
        }

        if (value.holds (typeof (Sidebar.MediaDrag))) {
            var media_drag = (Sidebar.MediaDrag) value.get_object ();
            Gee.List<MediaSource>? media = unserialize_media_sources (media_drag.source_ids);

            return media != null && media.size > 0 && targetable.internal_drop_received (media);
        }

        return false;
    }

    private void deliver_external_drop (Sidebar.Entry? entry, string[] uris, Gdk.DragAction action) {
        string[] dropped = uris;
        Idle.add (() => {
            drop_handler (entry, dropped, action);
            return Source.REMOVE;
        });
    }

    private Gdk.DragAction get_drop_action () {
        var keyboard = get_display ().get_default_seat ().get_keyboard ();
        Gdk.ModifierType state = keyboard != null ? keyboard.get_modifier_state () : 0;

        bool ctrl = (state & Gdk.ModifierType.CONTROL_MASK) != 0;
        bool alt = (state & Gdk.ModifierType.ALT_MASK) != 0;
        bool shift = (state & Gdk.ModifierType.SHIFT_MASK) != 0;

        if (ctrl && !alt) {
            return shift ? Gdk.DragAction.LINK : Gdk.DragAction.COPY;
        }

        return Gdk.DragAction.ASK;
    }

    private void on_new_search () {
        (new SavedSearchDialog ()).show ();
    }

    private void on_new_tag () {
        NewRootTagCommand creation_command = new NewRootTagCommand ();
        AppWindow.get_command_manager ().execute (creation_command);
        LibraryWindow.get_app ().rename_tag_in_sidebar (creation_command.get_created_tag ());
    }
}
