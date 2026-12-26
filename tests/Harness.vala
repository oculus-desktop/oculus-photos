/*
 * SPDX-License-Identifier: LGPL-2.1-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

// A throwaway home, and the library brought up in it the way main.vala does
namespace Harness {
    public string program;
    public string root;
    private bool library_ready = false;

    // Before anything asks GLib for a folder
    public void prepare_folders () {
        try {
            root = DirUtils.make_tmp ("photos-test-XXXXXX");
        } catch (Error e) {
            error ("%s", e.message);
        }

        Environment.set_variable ("HOME", root, true);
        foreach (unowned var name in new string[] { "data", "config", "cache" }) {
            Environment.set_variable ("XDG_%s_HOME".printf (name.up ()), Path.build_filename (root, name), true);
        }
    }

    public void start_library () {
        if (library_ready) {
            return;
        }

        unowned string[]? args = null;
        Gtk.init (ref args);
        CommandlineOptions.no_runtime_monitoring = true;
        AppDirs.init (program);
        GExiv2.initialize ();
        Photos.Application.init ();

        var import_dir = File.new_for_path (root).get_child ("Pictures");
        try {
            import_dir.make_directory_with_parents ();
            AppDirs.verify_data_dir ();
            AppDirs.verify_cache_dir ();
            new GLib.Settings (Config.FILES_PREFS_SCHEMA_NAME).set_string ("import-dir", import_dir.get_path ());

            Db.preconfigure (File.new_for_path (root).get_child ("photo.db"));
            Library.app_init ();
        } catch (Error e) {
            error ("%s", e.message);
        }

        string app_version;
        int schema_version;
        assert_cmpint (Db.verify_database (out app_version, out schema_version), CompareOperator.EQ, Db.VerifyResult.OK);

        Upgrades.init ();
        ThumbnailCache.init ();
        Tombstone.init ();
        LibraryPhoto.init (null);
        Video.init (null);
        Upgrades.get_instance ().execute ();
        LibraryMonitorPool.init ();
        MediaCollectionRegistry.init ();
        MediaCollectionRegistry.get_instance ().register_collection (LibraryPhoto.global);
        MediaCollectionRegistry.get_instance ().register_collection (Video.global);
        Event.init (null);
        Tag.init (null);
        MetadataWriter.init ();

        library_ready = true;
    }

    public File data_file (string name) {
        return File.new_for_path (Environment.get_variable ("TEST_DATA_DIR")).get_child (name);
    }

    // A new folder under the throwaway home
    public File folder (string name) {
        var folder = File.new_for_path (root).get_child (name);
        try {
            folder.make_directory_with_parents ();
        } catch (Error e) {
            error ("%s", e.message);
        }

        return folder;
    }

    // Writes a picture whose colour sets it apart from the others
    public File picture (File folder, string name, string type, uint32 rgba, int width = 64, int height = 48) {
        var pixbuf = new Gdk.Pixbuf (Gdk.Colorspace.RGB, false, 8, width, height);
        pixbuf.fill (rgba);
        var file = folder.get_child (name);
        try {
            pixbuf.save (file.get_path (), type);
        } catch (Error e) {
            error ("%s", e.message);
        }

        return file;
    }

    public void copy (File source, File destination) {
        try {
            source.copy (destination, FileCopyFlags.NONE);
        } catch (Error e) {
            error ("%s", e.message);
        }
    }

    // Imports files and folders where they are, and returns what became of each
    public ImportManifest import (File[] files) {
        var jobs = new Gee.ArrayList<BatchImportJob> ();
        foreach (var file in files) {
            jobs.add (new FileImportJob (file, false));
        }

        var batch = new BatchImport (jobs, "test", null);
        ImportManifest? result = null;
        var loop = new MainLoop ();
        batch.import_complete.connect ((manifest) => {
            result = manifest;
            loop.quit ();
        });
        batch.fatal_error.connect ((import_result, message) => error ("%s", message));
        var timeout = Timeout.add_seconds (60, () => {
            error ("the import did not finish");
        });
        batch.schedule ();
        loop.run ();
        Source.remove (timeout);

        return result;
    }
}
