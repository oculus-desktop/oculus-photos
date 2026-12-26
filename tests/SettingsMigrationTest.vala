/*
 * SPDX-License-Identifier: LGPL-2.1-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

// Run with GSETTINGS_BACKEND=memory and GSETTINGS_SCHEMA_DIR set to the compiled schemas
namespace SettingsMigrationTest {
    private class Fixture {
        public GLib.Settings old_files = new GLib.Settings ("io.elementary.photos.preferences.files");
        public GLib.Settings files = new GLib.Settings ("com.oculusdesktop.photos.preferences.files");
        public GLib.Settings root = new GLib.Settings ("com.oculusdesktop.photos");

        public void reset () {
            old_files.reset ("import-dir");
            files.reset ("import-dir");
            root.reset ("settings-migrated");
        }
    }

    private static Fixture fixture;

    private static void setup () {
        fixture = new Fixture ();
        fixture.reset ();
    }

    private static void teardown () {
        fixture.reset ();
        fixture = null;
    }

    private static void test_copies_what_was_set () {
        fixture.old_files.set_string ("import-dir", "/somewhere");

        SettingsMigration.run ();

        assert_cmpstr (fixture.files.get_string ("import-dir"), CompareOperator.EQ, "/somewhere");
        assert_true (fixture.root.get_boolean ("settings-migrated"));
    }

    private static void test_leaves_defaults_unset () {
        SettingsMigration.run ();

        assert_null (fixture.files.get_user_value ("import-dir"));
    }

    private static void test_keeps_a_newer_value () {
        fixture.old_files.set_string ("import-dir", "/old");
        fixture.files.set_string ("import-dir", "/new");

        SettingsMigration.run ();

        assert_cmpstr (fixture.files.get_string ("import-dir"), CompareOperator.EQ, "/new");
    }

    private static void test_runs_once () {
        SettingsMigration.run ();
        fixture.old_files.set_string ("import-dir", "/later");

        SettingsMigration.run ();

        assert_null (fixture.files.get_user_value ("import-dir"));
    }
}

int main (string[] args) {
    Test.init (ref args);

    var suite = new TestSuite ("settings-migration");
    suite.add (new TestCase ("copies-what-was-set", SettingsMigrationTest.setup,
                             SettingsMigrationTest.test_copies_what_was_set, SettingsMigrationTest.teardown));
    suite.add (new TestCase ("leaves-defaults-unset", SettingsMigrationTest.setup,
                             SettingsMigrationTest.test_leaves_defaults_unset, SettingsMigrationTest.teardown));
    suite.add (new TestCase ("keeps-a-newer-value", SettingsMigrationTest.setup,
                             SettingsMigrationTest.test_keeps_a_newer_value, SettingsMigrationTest.teardown));
    suite.add (new TestCase ("runs-once", SettingsMigrationTest.setup,
                             SettingsMigrationTest.test_runs_once, SettingsMigrationTest.teardown));
    TestSuite.get_root ().add_suite ((owned) suite);

    return Test.run ();
}
