// Installing the launcher on this Mac: the same procedures as
// install_windows.jai. Not done yet (NEXT_STEPS.md, macOS M2: move the .app
// to Applications); until then the Control Panel's page says so.

INSTALL_NAME     :: "Tokimeki Memorial English Patch";

Install_Info :: struct {
    checked:           bool;
    installed:         bool;
    running_installed: bool;
    same_build:        bool;
    version:           string;
    desktop_link:      bool;
    folder:            string;
    this_exe:          string;
}

install_check :: () -> Install_Info {
    info: Install_Info;
    info.checked = true;
    info.folder = copy_string("/Applications");
    info.this_exe = copy_string(os_executable_path());
    return info;
}

install_cleanup :: () {}

install_launcher :: (desktop_shortcut: bool) -> ok: bool, error: string {
    return false, "Installing isn't available on macOS yet: move the app to your Applications folder in the Finder.";
}

uninstall_launcher :: () -> ok: bool, error: string, quit_now: bool {
    return false, "Uninstalling isn't available on macOS yet: move the app from Applications to the Trash in the Finder.", false;
}

Install_Job :: struct {
    uninstall: bool;
    desktop:   bool;
    done:      bool;
    ok:        bool;
    quit_now:  bool;
    error:     string;
}

install_start :: (uninstall: bool, desktop: bool) -> *Install_Job {
    job := New(Install_Job);
    job.uninstall = uninstall;
    job.desktop = desktop;
    error: string;
    if uninstall  job.ok, error, job.quit_now = uninstall_launcher();
    else          job.ok, error = install_launcher(desktop);
    job.error = copy_string(error);
    job.done = true;
    return job;
}

install_job_free :: (job: *Install_Job) {
    free(job.error);
    free(job);
}

install_open_installed :: () -> bool { return false; }
