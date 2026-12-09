using Sit;
using GLib;
using Singularity.Git;
using Singularity;

namespace Singularity.Apps.Git {

    public class GitApp : Singularity.Application, Singularity.Migration.Migratable, Singularity.Startup.Bootable {
        private GitWindow? window = null;

        public GitApp() {
            base("dev.sinty.git",
                 ApplicationFlags.HANDLES_OPEN | ApplicationFlags.HANDLES_COMMAND_LINE);
            add_main_option("open-repository", 0, OptionFlags.NONE, OptionArg.NONE,
                            _("Choose a repository to open"), null);
        }

        protected override void startup() {
            base.startup();
            var prov = new Sit.CssProvider();
            prov.load_from_string(STYLE);
            var disp = Sit.Display.get_default();
            if (disp != null)
                Sit.StyleContext.add_provider_for_display(
                    disp, prov, Sit.STYLE_PROVIDER_PRIORITY_APPLICATION);
            setup_menu();
            GitIntents.install(this);
        }

        private void setup_menu() {
            var menu = new GLib.Menu();

            var file_menu = new GLib.Menu();
            var f1 = new GLib.Menu();
            f1.append(_("Open Repository…"), "win.open-repo");
            f1.append(_("Close Repository"), "win.close-repo");
            file_menu.append_section(null, f1);
            var f2 = new GLib.Menu();
            f2.append(_("Close Window"), "win.close");
            f2.append(_("Quit"), "app.quit");
            file_menu.append_section(null, f2);
            menu.append_submenu(_("File"), file_menu);

            var edit_menu = new GLib.Menu();
            edit_menu.append(_("Settings"), "app.settings");
            menu.append_submenu(_("Edit"), edit_menu);

            var view_menu = new GLib.Menu();
            var v1 = new GLib.Menu();
            v1.append(_("Working Changes"), "win.show-working");
            v1.append(_("Open Diff in New Window"), "win.detach-diff");
            view_menu.append_section(null, v1);
            var v2 = new GLib.Menu();
            v2.append(_("Refresh"), "win.refresh");
            view_menu.append_section(null, v2);
            menu.append_submenu(_("View"), view_menu);

            var repo_menu = new GLib.Menu();
            var sync = new GLib.Menu();
            sync.append(_("Fetch"), "win.fetch");
            sync.append(_("Pull"), "win.pull");
            sync.append(_("Push"), "win.push");
            repo_menu.append_section(null, sync);
            var changes = new GLib.Menu();
            changes.append(_("Stage All"), "win.stage-all");
            changes.append(_("Commit"), "win.commit");
            repo_menu.append_section(null, changes);
            var extra = new GLib.Menu();
            extra.append(_("New Branch…"), "win.new-branch");
            repo_menu.append_section(null, extra);
            menu.append_submenu(_("Repository"), repo_menu);

            set_menubar(menu);

            var settings_action = new SimpleAction("settings", null);
            settings_action.activate.connect(() => {
                try {
                    Singularity.Shell.ShellService shell = Bus.get_proxy_sync(
                        BusType.SESSION, "dev.sinty.desktop", "/dev/sinty/Shell");
                    shell.open_app_settings("dev.sinty.git");
                } catch (Error e) {
                    warning("Failed to open settings: %s", e.message);
                }
            });
            add_action(settings_action);

            set_accels_for_action("win.open-repo", { "<Control>o" });
            set_accels_for_action("win.close", { "<Control>w" });
            set_accels_for_action("win.refresh", { "<Control>r", "F5" });
            set_accels_for_action("win.commit", { "<Control>Return" });
            set_accels_for_action("app.settings", { "<Control>comma" });
        }

        public Singularity.Startup.Plan build_plan(Singularity.Startup.Request request) {
            var plan = new Singularity.Startup.Plan();
            plan.version = "git-1";
            if (request.kind == Singularity.Startup.RequestKind.SERVICE) {
                plan.main("ready", Singularity.Startup.Category.PREPARE, (c) => {})
                    .reaches(Singularity.Startup.Milestone.SHELL_READY)
                    .reaches(Singularity.Startup.Milestone.CONTENT_READY)
                    .reaches(Singularity.Startup.Milestone.INTERACTIVE);
                return plan;
            }
            plan.main("window", Singularity.Startup.Category.SHELL, (c) => {
                if (request.kind == Singularity.Startup.RequestKind.OPEN) open_files(request.files());
                else show_window();
                c.window = window;
            }).reaches(Singularity.Startup.Milestone.SHELL_READY)
              .reaches(Singularity.Startup.Milestone.CONTENT_READY)
              .reaches(Singularity.Startup.Milestone.INTERACTIVE);
            return plan;
        }

        public void handle_request(Singularity.Startup.Request request) {
            if (request.kind == Singularity.Startup.RequestKind.OPEN) open_files(request.files());
            else show_window();
        }

        private void show_window() {
            ensure_window();
            window.present();
        }

        private bool launches_plainly(ApplicationCommandLine cl) {
            if (cl.get_options_dict().contains("open-repository")) return false;
            var args = cl.get_arguments();
            for (int i = 1; i < args.length; i++) {
                if (!args[i].has_prefix("--")) return false;
            }
            return true;
        }

        public override int command_line(ApplicationCommandLine cl) {
            if (launches_plainly(cl)) {
                activate();
                return 0;
            }
            ensure_window();
            string cwd = cl.get_cwd() ?? Environment.get_current_dir();
            var args = cl.get_arguments();
            // Only open a repo when an explicit path argument is given. When
            // launched from the icon (no args) just show the welcome page -
            // don't auto-probe the current directory.
            for (int i = 1; i < args.length; i++) {
                if (args[i].has_prefix("--")) continue;
                var f = File.new_for_commandline_arg_and_cwd(args[i], cwd);
                window.open_repo_at.begin(f.get_path());
            }
            window.present();
            if (cl.get_options_dict().contains("open-repository"))
                window.choose_repository();
            return 0;
        }

        private void open_files(File[] files) {
            ensure_window();
            foreach (var f in files)
                window.open_repo_at.begin(f.get_path());
            window.present();
        }

        public GitWindow shown_window() {
            ensure_window();
            window.present();
            return window;
        }

        private void ensure_window() {
            if (window == null) adopt(new GitWindow(this));
        }

        private void adopt(GitWindow w) {
            window = w;
            w.close_request.connect(() => {
                if (window == w) window = null;
                return false;
            });
        }

        public Variant save_model() {
            return new VariantDict().end();
        }

        public async void restore_model(Variant model) throws Error {
        }

        public string window_kind(Sit.Window w) {
            if (w is GitWindow) return "git";
            if (w is DiffWindow) return "diff";
            return "";
        }

        public Variant save_window(Sit.Window w) {
            if (w is DiffWindow) return ((DiffWindow) w).save_migration();
            return ((GitWindow) w).save_migration();
        }

        public async Sit.Window? rebuild_window(string kind, Variant data) throws Error {
            if (kind == "diff") {
                string? top = Singularity.Migration.local_file(data.get_child_value(0).get_string()).get_path();
                if (top == null || !FileUtils.test(GLib.Path.build_filename(top, ".git"), FileTest.EXISTS)) return null;
                GitRepo? repo = window != null ? window.find_repo(top) : null;
                return DiffWindow.from_migration(this, repo ?? new GitRepo(top), data);
            }
            if (kind != "git") return null;
            if (window != null) window.destroy();
            var w = new GitWindow(this);
            adopt(w);
            yield w.restore_migration(data);
            return w;
        }

        private const string STYLE = """
        .git-repo-row { padding: 6px 10px; border-radius: 8px; }
        .git-repo-row.selected { background-color: alpha(@accent_bg_color, 0.18); }
        .git-branch-row { padding: 4px 10px; border-radius: 8px; }
        .git-branch-row.current { font-weight: 700; }
        .git-branch-row.current label { color: @accent_bg_color; }
        .git-commit-row { padding: 6px 10px; border-radius: 8px; }
        .git-commit-row.selected { background-color: alpha(@accent_bg_color, 0.20); }
        .git-commit-subject { font-weight: 600; }
        .git-ref-chip { background-color: alpha(@accent_bg_color, 0.25); border-radius: 6px;
                        padding: 0 6px; font-size: 11px; }
        .git-ref-chip.remote { background-color: alpha(@window_fg_color, 0.15); }
        .git-section-label { font-weight: 700; opacity: 0.6; font-size: 12px;
                             margin: 10px 8px 4px 8px; }
        .git-file-row { padding: 3px 8px; border-radius: 6px; }
        .git-file-row:hover { background-color: alpha(@window_fg_color, 0.08); }
        .git-state-M { color: @warning_color; }
        .git-state-A { color: @success_color; }
        .git-state-D { color: @error_color; }
        .git-state-U { color: @error_color; font-weight: 700; }
        .git-state-untracked { color: alpha(@text_color, 0.55); }
        .diff-add  { background-color: alpha(@success_color, 0.18); }
        .diff-del  { background-color: alpha(@error_color, 0.18); }
        .diff-hunk { color: @accent_color; }
        .git-commit-box { border-top: 1px solid alpha(@window_fg_color, 0.12); }
        .git-toolbar-pill { background-color: alpha(@window_fg_color, 0.08);
                            border-radius: 999px; padding: 2px; }
        .git-conflict-banner { background-color: alpha(@error_color, 0.18);
                               border-radius: 10px; padding: 8px 12px; }
        """;
    }
}
