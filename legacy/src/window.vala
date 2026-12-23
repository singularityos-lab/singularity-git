using Sit;
using GLib;
using Singularity.Git;
using Gee;
using Singularity;
using Singularity.Widgets;

namespace Singularity.Apps.Git {

    public enum ViewMode { WORKING, COMMIT }

    [GtkTemplate(ui = "/dev/sinty/git/ui/main.ui")]
    public class GitWindow : Singularity.Widgets.Window {
        private GitApp app;

        // Open repositories.
        private Gee.ArrayList<GitRepo> repos = new Gee.ArrayList<GitRepo>();
        private GitRepo? current = null;

        private ViewMode mode = ViewMode.WORKING;
        private string? selected_commit = null;
        // Files currently shown in the details pane (for the detach window).
        private Gee.ArrayList<DiffFileRef> _current_files = new Gee.ArrayList<DiffFileRef>();

        // Structural skeleton from ui/main.vetro.
        [GtkChild] unowned Paned   git_main_root;
        [GtkChild] unowned ListBox repo_list;
        [GtkChild] unowned Box     branches_box;     // holds local + remote sections
        [GtkChild] unowned Label   repo_status_lbl;
        [GtkChild] unowned ListBox commit_list;
        [GtkChild] unowned Button  working_btn;
        [GtkChild] unowned Label   working_badge;
        [GtkChild] unowned Box     file_list_box;
        [GtkChild] unowned Box     conflict_banner;
        [GtkChild] unowned Box     bottom_box;

        // Built in code (custom DiffView + dynamic commit box).
        private Label    details_title;
        private DiffView diff_view;
        private Revealer commit_revealer;
        private TextView commit_msg;
        private Button   commit_btn;

        public GitWindow(GitApp app) {
            Object(application: app);
            this.app = app;
            set_title(_("Git"));
            set_default_size(1280, 800);
            build_ui();
        }

        // ── UI ──────────────────────────────────────────────────────────────
        private Stack content_stack;

        private void build_ui() {
            setup_actions();
            setup_toolbar();

            // The repo/branch/commit lists and the details panes come from
            // ui/main.vetro (git_main_root). Wire their behaviour here.
            repo_list.row_selected.connect((row) => {
                if (row == null) return;
                int idx = row.get_index();
                if (idx >= 0 && idx < repos.size && repos[idx] != current) select_repo(repos[idx]);
            });
            commit_list.row_activated.connect(on_commit_activated);
            working_btn.clicked.connect(() => show_working_changes.begin());

            build_details_extras();

            content_stack = new Stack();
            content_stack.add_named(build_welcome(), "welcome");
            content_stack.add_named(git_main_root, "main");
            content_stack.visible_child_name = "welcome";
            set_content(content_stack);
        }

        private Widget build_welcome() {
            var wp = new Singularity.Widgets.WelcomePage();
            wp.app_icon_name = "dev.sinty.git";
            wp.title = _("Git");
            wp.subtitle = _("Branches, commits, diffs and conflicts across repositories.");
            wp.add_action(
                "folder-open",
                "Open Repository",
                "Pick a folder under Git version control\nto inspect its history and changes.",
                () => on_open_repo()
            );
            return wp;
        }

        private void show_main() {
            content_stack.visible_child_name = (repos.size > 0) ? "main" : "welcome";
        }

        // Repo-dependent toolbar buttons (disabled when no repo is open).
        private Button refresh_btn;
        private Button fetch_btn;
        private Button pull_btn;
        private Button push_btn;
        private Button branch_btn;
        private Button open_btn;
        private Button detach_btn;

        private void setup_toolbar() {
            open_btn = add_bubble_icon("folder-open-symbolic", _("Open Repository…"), () => on_open_repo());

            refresh_btn = add_bubble_icon("view-refresh-symbolic", _("Refresh"),
                                          () => { if (current != null) reload_repo.begin(); });

            branch_btn = add_bubble_icon("list-add-symbolic", _("New Branch…"), () => on_new_branch());

            // Fetch = sync (mail-send-receive is the reliable sync glyph;
            // emblem-synchronizing-symbolic is missing in the theme, so it
            // renders as tofu/emoji fallback).
            fetch_btn = add_bubble_icon("mail-send-receive-symbolic", _("Fetch"), () => run_repo_op.begin("fetch"));

            pull_btn = add_bubble_icon("folder-download-symbolic", _("Pull (fast-forward)"), () => run_repo_op.begin("pull"));

            push_btn = add_bubble_icon("send-to-symbolic", _("Push"), () => run_repo_op.begin("push"));

            detach_btn = add_bubble_icon("view-restore-symbolic",
                            _("Open diff in a separate window"),
                            () => detach_diff());

            update_toolbar_sensitivity();
        }

        private void setup_actions() {
            var act_open = new SimpleAction("open-repo", null);
            act_open.activate.connect(() => on_open_repo());
            add_action(act_open);

            var act_refresh = new SimpleAction("refresh", null);
            act_refresh.activate.connect(() => { if (current != null) reload_repo.begin(); });
            add_action(act_refresh);

            var act_branch = new SimpleAction("new-branch", null);
            act_branch.activate.connect(() => on_new_branch());
            add_action(act_branch);

            var act_fetch = new SimpleAction("fetch", null);
            act_fetch.activate.connect(() => run_repo_op.begin("fetch"));
            add_action(act_fetch);

            var act_pull = new SimpleAction("pull", null);
            act_pull.activate.connect(() => run_repo_op.begin("pull"));
            add_action(act_pull);

            var act_push = new SimpleAction("push", null);
            act_push.activate.connect(() => run_repo_op.begin("push"));
            add_action(act_push);

            var act_detach = new SimpleAction("detach-diff", null);
            act_detach.activate.connect(() => detach_diff());
            add_action(act_detach);

            var act_close_repo = new SimpleAction("close-repo", null);
            act_close_repo.activate.connect(() => { if (current != null) close_repo(current); });
            add_action(act_close_repo);

            var act_working = new SimpleAction("show-working", null);
            act_working.activate.connect(() => show_working_changes.begin());
            add_action(act_working);

            var act_stage_all = new SimpleAction("stage-all", null);
            act_stage_all.activate.connect(stage_all);
            add_action(act_stage_all);

            var act_commit = new SimpleAction("commit", null);
            act_commit.activate.connect(on_commit);
            add_action(act_commit);

            var act_close = new SimpleAction("close", null);
            act_close.activate.connect(() => close());
            add_action(act_close);
        }

        // Hide repo actions when there's no open repository.
        private void update_toolbar_sensitivity() {
            bool has = (current != null);
            foreach (string name in new string[] { "refresh", "new-branch", "fetch", "pull", "push", "detach-diff", "close-repo", "show-working" }) {
                var act = lookup_action(name) as SimpleAction;
                if (act != null) act.set_enabled(has);
            }
            foreach (string name in new string[] { "stage-all", "commit" }) {
                var act = lookup_action(name) as SimpleAction;
                if (act != null) act.set_enabled(has && mode == ViewMode.WORKING);
            }
            if (refresh_btn != null) refresh_btn.visible = has;
            if (fetch_btn != null)   fetch_btn.visible = has;
            if (pull_btn != null)    pull_btn.visible = has;
            if (push_btn != null)    push_btn.visible = has;
            if (branch_btn != null)  branch_btn.visible = has;
            if (open_btn != null)    open_btn.visible = has;
            if (detach_btn != null)  detach_btn.visible = has;
        }

        // DiffView is an app-local custom widget (not in the Singularity gir)
        // and the commit box carries dynamic placeholder logic, so both are
        // built here and appended into the template's bottom_box.
        private void build_details_extras() {
            // Kept for downstream `details_title.label = ...` calls but never appended.
            details_title = new Label("");

            diff_view = new DiffView();
            diff_view.vexpand = true;
            bottom_box.append(diff_view);

            // Commit message box (working mode only).
            commit_revealer = new Revealer();
            commit_revealer.transition_type = RevealerTransitionType.SLIDE_UP;
            var cbox = new Box(Orientation.VERTICAL, 6);
            cbox.add_css_class("git-commit-box");
            commit_msg = new TextView();
            commit_msg.wrap_mode = WrapMode.WORD_CHAR;
            commit_msg.add_css_class("git-commit-msg");
            // Placeholder via a sibling Label that hides as soon as the
            // buffer has text. GtkTextView has no placeholder property.
            var commit_overlay = new Overlay();
            commit_overlay.set_child(commit_msg);
            var commit_placeholder = new Label(_("Write a commit message…"));
            commit_placeholder.add_css_class("dim-label");
            commit_placeholder.halign = Align.START;
            commit_placeholder.valign = Align.START;
            commit_placeholder.margin_top = 6;
            commit_placeholder.margin_start = 8;
            commit_placeholder.can_target = false;
            commit_overlay.add_overlay(commit_placeholder);
            commit_msg.buffer.changed.connect(() => {
                commit_placeholder.visible = (commit_msg.buffer.text == "");
            });
            var msg_scroll = new ScrolledWindow();
            msg_scroll.min_content_height = 56;
            msg_scroll.max_content_height = 120;
            msg_scroll.set_child(commit_overlay);
            cbox.append(msg_scroll);

            var crow_wrap = new Box(Orientation.VERTICAL, 0);
            crow_wrap.margin_bottom = 6;
            var crow = new Box(Orientation.HORIZONTAL, 8);
            var stage_all_btn = new Button.with_label(_("Stage All"));
            stage_all_btn.clicked.connect(stage_all);
            crow.append(stage_all_btn);
            var spacer = new Box(Orientation.HORIZONTAL, 0); spacer.hexpand = true;
            crow.append(spacer);
            commit_btn = new Button.with_label(_("Commit"));
            commit_btn.add_css_class("suggested-action");
            commit_btn.clicked.connect(on_commit);
            crow.append(commit_btn);
            crow_wrap.append(crow);
            cbox.append(crow_wrap);
            commit_revealer.set_child(cbox);
            bottom_box.append(commit_revealer);
        }

        // ── Repo management ───────────────────────────────────────────────────
        public GitRepo? current_repo { get { return current; } }
        public Gee.List<GitRepo> open_repos { get { return repos; } }

        public GitRepo? find_repo(string top) {
            foreach (var r in repos) if (r.path == top) return r;
            return null;
        }

        public void show_repo(GitRepo repo) {
            if (current != repo) select_repo(repo);
        }

        public async void open_repo_at(string? p) {
            if (p == null) return;

            // A picked folder may itself be a repo, OR be a parent holding many
            // repos in subfolders. Discover every .git under it and open them all.
            var found = new Gee.ArrayList<string>();
            discover_repos(p, found, 0);

            if (found.size == 0) {
                // Nothing nested - p might still be a subdir of a repo. Ask git
                // directly so we can both open it and surface git's real error
                // (not found / dubious ownership / not a repo).
                var disc = yield GitRepo.run_in(p, { "git", "rev-parse", "--show-toplevel" });
                string top = disc.stdout_text.strip();
                if (!disc.ok || top == "") {
                    string detail = disc.stderr_text.strip();
                    if (detail == "" && disc.exit_code < 0)
                        detail = "Could not run git (is it installed and on PATH?)";
                    if (detail == "") detail = "No Git repositories found here.";
                    show_error(_("Can't Open Repository"), "%s\n\n%s".printf(p, detail));
                    return;
                }
                found.add(top);
            }

            GitRepo? to_select = null;
            foreach (var top in found) {
                remember_recent(top);
                GitRepo? existing = null;
                foreach (var r in repos) if (r.path == top) { existing = r; break; }
                if (existing != null) {
                    if (to_select == null) to_select = existing;
                    continue;
                }
                var repo = add_repo(top);
                if (to_select == null) to_select = repo;
            }
            if (to_select != null) select_repo(to_select);
        }

        private GitRepo add_repo(string top) {
            var repo = new GitRepo(top);
            repo.changed.connect(() => { if (current == repo) reload_repo.begin(); });
            repos.add(repo);
            add_repo_row(repo);
            return repo;
        }

        public Variant save_migration() {
            var paths = new VariantBuilder(new VariantType("as"));
            foreach (var r in repos) paths.add("s", Singularity.Migration.portable_path(File.new_for_path(r.path)));
            var d = new VariantDict();
            d.insert_value("repos", paths.end());
            d.insert_value("current", new Variant.string(current != null ? Singularity.Migration.portable_path(File.new_for_path(current.path)) : ""));
            d.insert_value("commit", new Variant.string(mode == ViewMode.COMMIT && selected_commit != null ? selected_commit : ""));
            return d.end();
        }

        public async void restore_migration(Variant data) {
            var d = new VariantDict(data);
            foreach (string p in (d.lookup_value("repos", VariantType.STRING_ARRAY) ?? new Variant.strv({})).get_strv()) {
                string? path = Singularity.Migration.local_file(p).get_path();
                if (path != null && find_repo(path) == null && FileUtils.test(GLib.Path.build_filename(path, ".git"), FileTest.EXISTS)) add_repo(path);
            }
            string commit = (d.lookup_value("commit", VariantType.STRING) ?? new Variant.string("")).get_string();
            if (commit != "") {
                mode = ViewMode.COMMIT;
                selected_commit = commit;
            }
            string wanted = (d.lookup_value("current", VariantType.STRING) ?? new Variant.string("")).get_string();
            string? top = wanted != "" ? Singularity.Migration.local_file(wanted).get_path() : null;
            GitRepo? repo = top != null ? find_repo(top) : null;
            if (repo == null && repos.size > 0) repo = repos[0];
            if (repo != null) {
                focus_repo(repo);
                yield reload_repo();
            }
            show_main();
        }

        private static void remember_recent(string path) {
            Sit.RecentManager.get_default().add_full(File.new_for_path(path).get_uri(), Sit.RecentData() {
                display_name = GLib.Path.get_basename(path),
                mime_type = "inode/directory",
                app_name = "singularity-git",
                app_exec = "singularity-git %u"
            });
        }

        // Recursively collect repository roots (directories containing a .git)
        // under `dir`. Stops descending once a repo is found (its working tree
        // isn't searched for more), skips hidden dirs / node_modules / symlinks,
        // and is depth- and count-bounded so a huge tree can't hang the app.
        private void discover_repos(string dir, Gee.ArrayList<string> outp, int depth) {
            if (outp.size >= 200) return;
            if (FileUtils.test(GLib.Path.build_filename(dir, ".git"), FileTest.EXISTS)) {
                outp.add(dir);
                return;
            }
            if (depth >= 5) return;
            try {
                var d = Dir.open(dir, 0);
                string? name;
                while ((name = d.read_name()) != null) {
                    if (name.has_prefix(".")) continue;
                    if (name == "node_modules") continue;
                    string child = GLib.Path.build_filename(dir, name);
                    if (FileUtils.test(child, FileTest.IS_DIR)
                        && !FileUtils.test(child, FileTest.IS_SYMLINK)) {
                        discover_repos(child, outp, depth + 1);
                    }
                }
            } catch (Error e) {
                // Unreadable directory: skip it.
            }
        }

        private void add_repo_row(GitRepo repo) {
            var row = new ListBoxRow();
            row.add_css_class("git-repo-row");
            var b = new Box(Orientation.HORIZONTAL, 8);
            b.append(new Image.from_icon_name("folder-symbolic"));
            var lbl = new Label(repo.display_name);
            lbl.halign = Align.START; lbl.hexpand = true;
            lbl.ellipsize = Pango.EllipsizeMode.MIDDLE;
            b.append(lbl);
            var close = new Button.from_icon_name("window-close-symbolic");
            close.add_css_class("flat");
            close.tooltip_text = _("Close repository");
            close.clicked.connect(() => close_repo(repo));
            b.append(close);
            row.set_child(b);
            repo_list.append(row);
        }

        private void close_repo(GitRepo repo) {
            int idx = repos.index_of(repo);
            if (idx < 0) return;
            repos.remove(repo);
            var row = repo_list.get_row_at_index(idx);
            if (row != null) repo_list.remove(row);
            if (current == repo) {
                current = repos.size > 0 ? repos[0] : null;
                if (current != null) select_repo(current);
                else { clear_views(); set_title(_("Git")); }
            }
            update_toolbar_sensitivity();
            show_main();
        }

        private void select_repo(GitRepo repo) {
            focus_repo(repo);
            reload_repo.begin();
        }

        private void focus_repo(GitRepo repo) {
            current = repo;
            set_title(_("Git - ") + repo.display_name);
            // sync sidebar selection highlight
            int idx = repos.index_of(repo);
            var row = repo_list.get_row_at_index(idx);
            if (row != null) repo_list.select_row(row);
            update_toolbar_sensitivity();
            show_main();
        }

        private bool _reloading = false;
        private bool _reload_again = false;

        private async void reload_repo() {
            if (current == null) return;
            // Serialize: two overlapping reloads (e.g. fetch fires both the
            // `changed` signal AND an explicit reload) would each clear the
            // empty lists then both append, doubling every row. Coalesce.
            if (_reloading) { _reload_again = true; return; }
            _reloading = true;
            yield refresh_branches();
            yield refresh_log();
            if (mode == ViewMode.WORKING) yield show_working_changes();
            else if (selected_commit != null) yield show_commit(selected_commit);
            _reloading = false;
            if (_reload_again) { _reload_again = false; reload_repo.begin(); }
        }

        // ── Branches ───────────────────────────────────────────────────────
        private async void refresh_branches() {
            child_clear(branches_box);
            if (current == null) return;
            var bs = yield current.branches();
            // local first, then remotes
            append_branch_section("Local", bs, false);
            append_branch_section("Remote", bs, true);

            var st = yield current.status();
            string s = "on %s".printf(st.branch);
            if (st.ahead > 0) s += "  ↑%d".printf(st.ahead);
            if (st.behind > 0) s += "  ↓%d".printf(st.behind);
            repo_status_lbl.label = s;
            int total = st.staged.size + st.unstaged.size + st.untracked.size + st.conflicts.size;
            working_badge.label = total.to_string();
            working_badge.visible = total > 0;
        }

        private void append_branch_section(string title, Gee.ArrayList<BranchInfo> bs, bool remote) {
            bool any = false;
            foreach (var b in bs) if (b.is_remote == remote) { any = true; break; }
            if (!any) return;
            var lbl = new Label(title);
            lbl.add_css_class("git-section-label");
            lbl.halign = Align.START;
            branches_box.append(lbl);
            foreach (var b in bs) {
                if (b.is_remote != remote) continue;
                branches_box.append(make_branch_row(b));
            }
        }

        private Widget make_branch_row(BranchInfo b) {
            var btn = new Button();
            btn.add_css_class("flat");
            btn.add_css_class("git-branch-row");
            if (b.is_current) btn.add_css_class("current");
            var row = new Box(Orientation.HORIZONTAL, 6);
            row.append(new Image.from_icon_name(
                b.is_remote ? "network-server-symbolic" : "media-playlist-shuffle-symbolic"));
            var lbl = new Label(b.name);
            lbl.halign = Align.START; lbl.hexpand = true;
            lbl.ellipsize = Pango.EllipsizeMode.MIDDLE;
            row.append(lbl);
            if (b.ahead > 0 || b.behind > 0) {
                var t = new Label(_("↑%d ↓%d").printf(b.ahead, b.behind));
                t.add_css_class("caption"); t.add_css_class("dim-label");
                row.append(t);
            }
            btn.set_child(row);
            string bname = b.name;
            btn.clicked.connect(() => {
                if (current == null) return;
                current.checkout.begin(bname, (o, r) => {
                    var res = current.checkout.end(r);
                    if (!res.ok) toast("Checkout failed: " + res.stderr_text);
                });
            });
            return btn;
        }

        // ── Commit log ───────────────────────────────────────────────────────
        private async void refresh_log() {
            child_clear_listbox(commit_list);
            if (current == null) return;
            var commits = yield current.log(500);
            foreach (var c in commits) {
                var row = (ListBoxRow) make_commit_row(c);
                commit_list.append(row);
                if (mode == ViewMode.COMMIT && c.hash == selected_commit) commit_list.select_row(row);
            }
        }

        private Widget make_commit_row(CommitInfo c) {
            var row = new ListBoxRow();
            row.add_css_class("git-commit-row");
            row.set_data<string>("hash", c.hash);
            var b = new Box(Orientation.HORIZONTAL, 8);

            // Lane dot (simple graph hint).
            var dot = new Box(Orientation.HORIZONTAL, 0);
            dot.set_size_request(8 + c.lane * 10, 0);
            var marker = new Image.from_icon_name("media-record-symbolic");
            marker.pixel_size = 10;
            b.append(dot);
            b.append(marker);

            var col = new Box(Orientation.VERTICAL, 1);
            col.hexpand = true;
            var top = new Box(Orientation.HORIZONTAL, 6);
            // ref chips
            foreach (var rf in c.refs) {
                var chip = new Label(rf);
                chip.add_css_class("git-ref-chip");
                if (rf.has_prefix("origin/")) chip.add_css_class("remote");
                top.append(chip);
            }
            var subj = new Label(c.subject);
            subj.halign = Align.START; subj.hexpand = true;
            subj.ellipsize = Pango.EllipsizeMode.END;
            subj.add_css_class("git-commit-subject");
            top.append(subj);
            col.append(top);

            var meta = new Label(_("%s · %s · %s").printf(
                c.short_hash, c.author_name, c.relative_date));
            meta.halign = Align.START;
            meta.add_css_class("caption"); meta.add_css_class("dim-label");
            col.append(meta);
            b.append(col);

            row.set_child(b);
            return row;
        }

        private void on_commit_activated(ListBoxRow row) {
            string? h = row.get_data<string>("hash");
            if (h != null) show_commit.begin(h);
        }

        // ── Details: commit view ──────────────────────────────────────────────
        private async void show_commit(string hash) {
            if (current == null) return;
            mode = ViewMode.COMMIT;
            selected_commit = hash;
            update_toolbar_sensitivity();
            commit_revealer.reveal_child = false;
            conflict_banner.visible = false;
            working_badge.visible = working_badge.visible; // unchanged

            details_title.label = _("Commit ") + hash.substring(0, int.min(10, hash.length));
            child_clear(file_list_box);
            _current_files.clear();
            var files = yield current.commit_files(hash);
            foreach (var f in files) {
                file_list_box.append(make_file_row(f, FileState.MODIFIED, "commit"));
                _current_files.add(new DiffFileRef(f, FileState.MODIFIED, "commit"));
            }
            string d = yield current.diff_commit(hash);
            diff_view.show_diff(d);
        }

        // ── Details: working changes ──────────────────────────────────────────
        private async void show_working_changes() {
            if (current == null) return;
            mode = ViewMode.WORKING;
            selected_commit = null;
            update_toolbar_sensitivity();
            details_title.label = _("Working Changes");
            commit_revealer.reveal_child = true;

            var st = yield current.status();
            conflict_banner.visible = st.has_conflicts;

            child_clear(file_list_box);
            _current_files.clear();
            int total = st.staged.size + st.unstaged.size + st.untracked.size + st.conflicts.size;
            working_badge.label = total.to_string();
            working_badge.visible = total > 0;

            if (st.conflicts.size > 0) {
                file_list_box.append(section_label("Conflicts"));
                foreach (var fc in st.conflicts) {
                    file_list_box.append(make_file_row(fc.path, FileState.CONFLICTED, "conflict"));
                    _current_files.add(new DiffFileRef(fc.path, FileState.CONFLICTED, "conflict"));
                }
            }
            if (st.staged.size > 0) {
                file_list_box.append(section_label("Staged"));
                foreach (var fc in st.staged) {
                    file_list_box.append(make_file_row(fc.path, fc.state, "staged"));
                    _current_files.add(new DiffFileRef(fc.path, fc.state, "staged"));
                }
            }
            if (st.unstaged.size > 0) {
                file_list_box.append(section_label("Changes"));
                foreach (var fc in st.unstaged) {
                    file_list_box.append(make_file_row(fc.path, fc.state, "unstaged"));
                    _current_files.add(new DiffFileRef(fc.path, fc.state, "unstaged"));
                }
            }
            if (st.untracked.size > 0) {
                file_list_box.append(section_label("Untracked"));
                foreach (var fc in st.untracked) {
                    file_list_box.append(make_file_row(fc.path, FileState.UNTRACKED, "untracked"));
                    _current_files.add(new DiffFileRef(fc.path, FileState.UNTRACKED, "untracked"));
                }
            }
            if (total == 0) {
                diff_view.show_message("Working tree clean - nothing to commit.");
            }
        }

        private Widget section_label(string t) {
            var l = new Label(t);
            l.add_css_class("git-section-label");
            l.halign = Align.START;
            return l;
        }

        private Widget make_file_row(string path, FileState st, string kind) {
            var row = new Box(Orientation.HORIZONTAL, 6);
            row.add_css_class("git-file-row");

            string letter = state_letter(st);
            var sl = new Label(letter);
            sl.add_css_class(state_css(st));
            sl.width_chars = 1;
            row.append(sl);

            var btn = new Button();
            btn.add_css_class("flat");
            btn.hexpand = true;
            var lbl = new Label(path);
            lbl.halign = Align.START; lbl.hexpand = true;
            lbl.ellipsize = Pango.EllipsizeMode.MIDDLE;
            btn.set_child(lbl);
            btn.clicked.connect(() => on_file_clicked.begin(path, st, kind));
            row.append(btn);

            // Action button depends on kind.
            if (kind == "staged") {
                var unb = new Button.from_icon_name("list-remove-symbolic");
                unb.add_css_class("flat"); unb.tooltip_text = _("Unstage");
                unb.clicked.connect(() => current.unstage.begin(path, (o, r) => {
                    current.unstage.end(r); show_working_changes.begin();
                }));
                row.append(unb);
            } else if (kind == "unstaged" || kind == "untracked") {
                var ad = new Button.from_icon_name("list-add-symbolic");
                ad.add_css_class("flat"); ad.tooltip_text = _("Stage");
                ad.clicked.connect(() => current.stage.begin(path, (o, r) => {
                    current.stage.end(r); show_working_changes.begin();
                }));
                row.append(ad);
                if (kind == "unstaged") {
                    var disc = new Button.from_icon_name("edit-undo-symbolic");
                    disc.add_css_class("flat"); disc.tooltip_text = _("Discard changes");
                    disc.clicked.connect(() => current.discard.begin(path, (o, r) => {
                        current.discard.end(r); show_working_changes.begin();
                    }));
                    row.append(disc);
                }
            } else if (kind == "conflict") {
                var open = new Button.from_icon_name("document-edit-symbolic");
                open.add_css_class("flat"); open.tooltip_text = _("Open in editor");
                open.clicked.connect(() => open_in_editor(path));
                row.append(open);
                var mark = new Button.from_icon_name("object-select-symbolic");
                mark.add_css_class("flat"); mark.tooltip_text = _("Mark resolved (stage)");
                mark.clicked.connect(() => current.stage_conflict_resolved.begin(path, (o, r) => {
                    current.stage_conflict_resolved.end(r); show_working_changes.begin();
                }));
                row.append(mark);
            }
            return row;
        }

        private async void on_file_clicked(string path, FileState st, string kind) {
            if (current == null) return;
            string d;
            if (kind == "commit") {
                d = yield current.diff_commit(selected_commit, path);
            } else if (kind == "staged") {
                d = yield current.diff_working(path, true);
            } else if (kind == "untracked") {
                d = yield current.diff_untracked(path);
            } else {
                d = yield current.diff_working(path, false);
            }
            if (d.strip() == "") diff_view.show_message("(no textual diff)");
            else diff_view.show_diff(d);
        }

        private void open_in_editor(string path) {
            if (current == null) return;
            string full = GLib.Path.build_filename(current.path, path);
            try {
                Process.spawn_command_line_async(
                    "/opt/local/bin/singularity-edit " + GLib.Shell.quote(full));
            } catch (Error e) {
                try { GLib.AppInfo.launch_default_for_uri(
                    File.new_for_path(full).get_uri(), null); } catch (Error e2) {}
            }
        }

        // ── Actions ───────────────────────────────────────────────────────────
        private void stage_all() {
            if (current != null) current.stage_all.begin((o, r) => {
                current.stage_all.end(r); show_working_changes.begin();
            });
        }

        private void on_commit() {
            if (current == null) return;
            TextIter s, e;
            commit_msg.buffer.get_bounds(out s, out e);
            string msg = commit_msg.buffer.get_text(s, e, false).strip();
            if (msg == "") { toast("Enter a commit message."); return; }
            current.commit.begin(msg, (o, r) => {
                var res = current.commit.end(r);
                if (res.ok) { commit_msg.buffer.text = ""; show_working_changes.begin(); }
                else toast("Commit failed: " + res.stderr_text);
            });
        }

        private async void run_repo_op(string op) {
            if (current == null) return;
            GitResult res;
            if (op == "fetch") res = yield current.fetch();
            else if (op == "pull") res = yield current.pull();
            else if (op == "push") res = yield current.push();
            else return;
            if (!res.ok) toast(op + " failed: " + res.stderr_text);
            else toast(op + " ok");
            yield reload_repo();
        }

        // Held as a field: a FileChooserNative kept only as a local var gets
        // freed when on_open_repo() returns, BEFORE the portal delivers the
        // response - so the dialog opens, you pick a folder, and nothing
        // happens ("rimane muto").
        private Sit.FileChooserNative? _open_dialog = null;

        public void choose_repository() {
            on_open_repo();
        }

        private void on_open_repo() {
            _open_dialog = new Sit.FileChooserNative(
                "Open Repository", this, Sit.FileChooserAction.SELECT_FOLDER,
                "Open", "Cancel");
            _open_dialog.response.connect((id) => {
                if (id == Sit.ResponseType.ACCEPT) {
                    var f = _open_dialog.get_file();
                    if (f != null) {
                        // get_path() can be null for portal-returned folders -
                        // fall back to resolving the URI so the picker isn't mute.
                        string? path = f.get_path();
                        if (path == null) {
                            try { path = Filename.from_uri(f.get_uri()); }
                            catch (Error e) { path = null; }
                        }
                        if (path != null) open_repo_at.begin(path);
                        else toast("Couldn't resolve the selected folder path.");
                    }
                }
                _open_dialog = null;
            });
            _open_dialog.show();
        }

        // Pop the diff out into its own window (Leafs/browser-style floating
        // controls) with the current changes listed on the left.
        private void detach_diff() {
            if (current == null || _current_files.size == 0) return;
            string title = (mode == ViewMode.COMMIT && selected_commit != null)
                ? "Commit %s".printf(selected_commit.substring(0, int.min(10, selected_commit.length)))
                : "Working Changes";
            // Copy the list so the window owns its own snapshot.
            var snapshot = new Gee.ArrayList<DiffFileRef>();
            foreach (var f in _current_files) snapshot.add(f);
            var win = new DiffWindow(app, current,
                (mode == ViewMode.COMMIT) ? selected_commit : null, title, snapshot);
            win.present();
        }

        private void on_new_branch() {
            if (current == null) return;
            // Use the shared Singularity dialog (same as Files' New Folder /
            // Properties), not a bare Sit.Window.
            var dialog = new Singularity.Widgets.AppDialog(app, false);
            dialog.title = _("New Branch");
            dialog.transient_for = this;
            dialog.set_default_size(380, 170);

            var box = new Box(Orientation.VERTICAL, 16);
            box.margin_top = 24; box.margin_bottom = 24;
            box.margin_start = 24; box.margin_end = 24;

            var entry = new Entry();
            entry.placeholder_text = _("branch name");
            entry.hexpand = true;
            Singularity.Widgets.ContextMenu.attach_editable(entry);
            box.append(entry);

            var btn_box = new Box(Orientation.HORIZONTAL, 8);
            btn_box.halign = Align.END;
            var cancel = new Button.with_label(_("Cancel"));
            cancel.add_css_class("flat");
            cancel.clicked.connect(() => dialog.close());
            dialog.set_cancel_button(cancel);
            var create = new Button.with_label(_("Create & Checkout"));
            create.add_css_class("suggested-action");
            create.clicked.connect(() => {
                string name = entry.text.strip();
                if (name == "") return;
                current.create_branch.begin(name, true, (o, r) => {
                    var res = current.create_branch.end(r);
                    if (!res.ok) show_error(_("Branch Failed"), res.stderr_text.strip());
                });
                dialog.close();
            });
            btn_box.append(cancel);
            btn_box.append(create);
            box.append(btn_box);

            var key_ctrl = new EventControllerKey();
            key_ctrl.key_pressed.connect((kv, kc, mstate) => {
                if (kv == Sit.Key.Return || kv == Sit.Key.KP_Enter) { create.clicked(); return true; }
                return false;
            });
            entry.add_controller(key_ctrl);

            dialog.content_box.append(box);
            dialog.present();
        }

        // ── Helpers ───────────────────────────────────────────────────────────
        private void clear_views() {
            child_clear(branches_box);
            child_clear_listbox(commit_list);
            child_clear(file_list_box);
            diff_view.clear();
            repo_status_lbl.label = "";
        }

        private void child_clear(Box b) {
            Widget? c = b.get_first_child();
            while (c != null) { Widget n = c.get_next_sibling(); b.remove(c); c = n; }
        }

        private void child_clear_listbox(ListBox lb) {
            Widget? c = lb.get_first_child();
            while (c != null) { Widget n = c.get_next_sibling(); lb.remove(c); c = n; }
        }

        private string state_letter(FileState st) {
            switch (st) {
                case FileState.MODIFIED:   return "M";
                case FileState.ADDED:      return "A";
                case FileState.DELETED:    return "D";
                case FileState.RENAMED:    return "R";
                case FileState.CONFLICTED: return "U";
                case FileState.UNTRACKED:  return "?";
                default: return "•";
            }
        }

        private string state_css(FileState st) {
            switch (st) {
                case FileState.ADDED:      return "git-state-A";
                case FileState.DELETED:    return "git-state-D";
                case FileState.CONFLICTED: return "git-state-U";
                case FileState.UNTRACKED:  return "git-state-untracked";
                default: return "git-state-M";
            }
        }

        private void toast(string msg) {
            details_title.set_tooltip_text(msg);
            warning("git: %s", msg);
        }

        // Visible, dismissable error (used for repo-open failures etc.).
        private void show_error(string title, string detail) {
            warning("git: %s - %s", title, detail);
            var dlg = new ConfirmDialog.message ((Sit.Application) application, title, "dialog-error-symbolic", detail, _("Close"));
            dlg.transient_for = this;
            dlg.present();
        }
    }
}
