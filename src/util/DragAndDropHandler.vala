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

//
// DragAndDropHandler makes a Page a drag-and-drop source of its selection.  (DnD Destination handling is handled by
// the appropriate AppWindow, i.e. LibraryWindow and DirectWindow). Assumes the Page's ViewCollection holds
// MediaSources.
//
// Other apps receive files: the originals, or for edited photos an export with the edits, as the file type the photo
// has and at its original size.
//
public class DragAndDropHandler {
    private weak Page page;
    private Gtk.Widget event_source;
    private Gtk.DragSource source;

    public DragAndDropHandler (Page page) {
        this.page = page;
        this.event_source = page.get_event_source ();
        assert (event_source != null);

        source = new Gtk.DragSource ();
        source.actions = Gdk.DragAction.COPY;
        source.prepare.connect (on_prepare);
        source.drag_begin.connect (on_drag_begin);
        event_source.add_controller (source);
    }

    ~DragAndDropHandler () {
        page = null;
        event_source = null;
    }

    private Gdk.ContentProvider? on_prepare (double x, double y) {
        if (page == null || page.get_view ().get_selected_count () == 0 || page.is_drag_selecting ()) {
            return null;
        }

        debug ("on_prepare (%s)", page.page_name);

        var sources = (Gee.Collection<MediaSource>) page.get_view ().get_selected_sources ();
        File[] files = {};
        foreach (var media in sources) {
            files += file_to_offer (media);
        }

        var drag = new Sidebar.MediaDrag ();
        drag.source_ids = serialize_media_sources (sources);

        return new Gdk.ContentProvider.union ({
            new Gdk.ContentProvider.for_value (drag),
            new Gdk.ContentProvider.for_value (new Gdk.FileList.from_array (files))
        });
    }

    private static File file_to_offer (MediaSource media) {
        var photo = media as Photo;
        if (photo == null || !photo.has_alterations () || photo.get_file_format () == PhotoFileFormat.RAW) {
            return media.get_file ();
        }

        try {
            return photo.get_modified_file ();
        } catch (Error e) {
            warning ("Unable to export %s for dragging: %s", photo.to_string (), e.message);
            return media.get_file ();
        }
    }

    private void on_drag_begin (Gdk.Drag drag) {
        if (page == null || page.get_view ().get_selected_count () == 0) {
            return;
        }

        // use the first media item as the icon
        ThumbnailSource thumb = (ThumbnailSource) page.get_view ().get_selected_at (0).source;

        try {
            var icon = thumb.get_thumbnail (128);
            if (icon != null) {
                source.set_icon (Gdk.Texture.for_pixbuf (icon), 0, 0);
            }
        } catch (Error err) {
            warning ("Unable to fetch icon for drag-and-drop from %s: %s", thumb.to_string (), err.message);
        }
    }
}
