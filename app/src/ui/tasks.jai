// Background work for the UI.
//
// Rule: nothing that can touch a disk, the network or the shell runs on the
// UI thread. A disc on a USB or network drive can take seconds to read, a
// disconnected network folder can hang for half a minute, and shell calls
// wait on Explorer (an "Open folder" once froze the app for 20 s). Each
// such job is a Task: a thread the UI polls each frame without waiting.
// Results are heap copies, handed over once the thread has finished.

Task :: struct {
    thread:  Thread;
    work:    (task: *Task) -> ();
    started: float64;
}

task_start :: (t: *Task, work: (task: *Task) -> ()) {
    t.work = work;
    t.started = seconds_since_init();
    proc :: (thread: *Thread) -> s64 {
        task := cast(*Task) thread.data;
        task.work(task);
        return 0;
    }
    thread_init(*t.thread, proc);
    t.thread.data = t;
    thread_start(*t.thread);
}

// True once the work is done (never blocks). Call once; it frees the thread.
task_finished :: (t: *Task) -> bool {
    if !thread_is_done(*t.thread, 0)  return false;
    thread_deinit(*t.thread);
    return true;
}

// How long it has been running, to show "checking..." only when it's slow
// (so a fast check doesn't flicker).
task_age :: (t: *Task) -> float64 { return seconds_since_init() - t.started; }

SLOW_TASK_SECONDS :: 0.15;

// --- Identifying a picked disc (and the default output folder) ---

Disc_Task :: struct {
    #as using task: Task;
    path:          string;   // what the user picked (heap)
    bundle:        *Bundle;
    // Results (heap)
    check:            Disc_Check;
    output:           string;
    output_problem:   string;
    output_not_empty: bool;
}

start_disc_task :: (path: string, bundle: *Bundle) -> *Disc_Task {
    t := New(Disc_Task);
    t.path = copy_string(path);
    t.bundle = bundle;
    work :: (task: *Task) {
        t := cast(*Disc_Task) task;
        check := check_disc(t.path, t.bundle);
        t.check = disc_check_to_heap(check);
        if check.status == .OK {
            t.output = copy_string(default_output_folder(*t.check.disc));
            t.output_problem, t.output_not_empty = check_output(*t.check.disc, t.output);
        }
        reset_temporary_storage();
    }
    task_start(t, work);
    return t;
}

free_disc_task :: (t: *Disc_Task, keep_results := false) {
    free(t.path);
    if !keep_results { disc_check_free(*t.check); free(t.output); free(t.output_problem); }
    free(t);
}

// Problem with the output folder (heap, "" if none) and whether it has files.
check_output :: (disc: *Disc, output: string) -> problem: string, not_empty: bool {
    problem := check_output_folder(disc, output, overwrite = true);
    _, not_empty := check_output_folder(disc, output, overwrite = false);
    return copy_string(problem), not_empty;
}

// --- Re-checking the output folder (after choosing another, or a patch) ---

Output_Task :: struct {
    #as using task: Task;
    disc:   Disc;      // a heap copy of the fields check_output_folder reads
    output: string;    // heap
    problem:   string; // heap
    not_empty: bool;
}

start_output_task :: (disc: *Disc, output: string) -> *Output_Task {
    t := New(Output_Task);
    t.disc.folder = copy_string(disc.folder);
    t.output = copy_string(output);
    work :: (task: *Task) {
        t := cast(*Output_Task) task;
        t.problem, t.not_empty = check_output(*t.disc, t.output);
        reset_temporary_storage();
    }
    task_start(t, work);
    return t;
}

free_output_task :: (t: *Output_Task) {
    free(t.disc.folder);
    free(t.output);
    free(t.problem);
    free(t);
}

// --- File and folder pickers ---
// The dialog runs on its own thread (with its own COM apartment), owned by
// the app window: Windows keeps it on top and disables the window behind it,
// while the app keeps animating instead of stopping until it closes.

Dialog_Purpose :: enum u8 { DISC; OUTPUT; CARD; CARD_VIEW; TRANSLATION; }   // CARD imports a card; CARD_VIEW opens one in the Save Viewer

Dialog_Task :: struct {
    #as using task: Task;
    purpose:      Dialog_Purpose;
    title:        string;   // heap
    start_folder: string;   // heap; "" = Downloads
    pick_folder:  bool;
    result:       string;   // heap, "" if cancelled
}

start_dialog_task :: (purpose: Dialog_Purpose, title: string, start_folder: string, pick_folder := false) -> *Dialog_Task {
    t := New(Dialog_Task);
    t.purpose = purpose;
    t.title = copy_string(title);
    t.start_folder = copy_string(start_folder);
    t.pick_folder = pick_folder;
    work :: (task: *Task) {
        t := cast(*Dialog_Task) task;
        com_thread_begin();
        folder := ifx t.start_folder.count then t.start_folder else known_folder(.DOWNLOADS);
        t.result = copy_string(pick_file(t.title, folder, t.pick_folder, cards = t.purpose == .CARD || t.purpose == .CARD_VIEW,
                                         translations = t.purpose == .TRANSLATION));
        com_thread_end();
        reset_temporary_storage();
    }
    task_start(t, work);
    return t;
}

free_dialog_task :: (t: *Dialog_Task) {
    free(t.title);
    free(t.start_folder);
    free(t.result);
    free(t);
}

// --- Saving settings.ini (the last folder, the PC side's disc and display) ---

Settings_Task :: struct {
    #as using task: Task;
    path: string;   // heap
    text: string;   // heap
}

start_settings_task :: (path: string, text: string) -> *Settings_Task {
    t := New(Settings_Task);
    t.path = copy_string(path);
    t.text = copy_string(text);
    work :: (task: *Task) {
        t := cast(*Settings_Task) task;
        write_entire_file(t.path, t.text);
    }
    task_start(t, work);
    return t;
}

free_settings_task :: (t: *Settings_Task) {
    free(t.path);
    free(t.text);
    free(t);
}
