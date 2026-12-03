// tokipatch-cli.exe: the patch engine without a window.
//
//   tokipatch-cli <game.cue | Track 1 .bin | folder> [-o FOLDER] [-f] [--verify] [--bundle FILE]
//
// Same defaults as `python -m tokipatch`: the copy goes to "<input folder> [English]".
// --verify then reads the whole output data track and checks it against the
// CRC the Python patcher's output has (stored in the bundle).

#import "Basic";
#import "String";
#import "File";
#import "Thread";
#import "Atomics";
#if OS == .WINDOWS {
    #import "Windows";
    #import "Windows_Utf8";
    #load "platform/files_windows.jai";
} else {
    #import "POSIX";
    #load "platform/files_posix.jai";
}

#load "version.jai";
#load "patch/patch.jai";

#scope_file
#if OS == .WINDOWS {
    kernel32c :: #library,system "kernel32";
    SetConsoleOutputCP :: (code_page: u32) -> BOOL #foreign kernel32c;
}

usage :: #string END
Usage: tokipatch-cli <game.cue | Track 1 .bin | folder> [options]

  -o FOLDER       write the English copy to FOLDER (default: "<input folder> [English]")
  -f              write into FOLDER even if it already has files in it
  --verify        afterwards, hash the whole output data track and compare it
                  with the expected English image
  --bundle FILE   use this .tkp patch bundle instead of the built-in one
  --version       print the version
END

#scope_export
main :: () {
    #if OS == .WINDOWS  SetConsoleOutputCP(65001);
    exit_code := run(os_command_line_arguments());
    exit(cast(s32) exit_code);
}

run :: (args: [] string) -> int {
    input, output, bundle_path: string;
    force, verify: bool;
    i := 1;
    while i < args.count {
        a := args[i];
        if a == "-o" || a == "--output" {
            i += 1; if i >= args.count { print("%", usage); return 2; }
            output = args[i];
        } else if a == "--bundle" {
            i += 1; if i >= args.count { print("%", usage); return 2; }
            bundle_path = args[i];
        } else if a == "-f" || a == "--force"  force = true;
        else if a == "--verify"  verify = true;
        else if a == "-h" || a == "--help" { print("%", usage); return 0; }
        else if a == "--version" { print("tokipatch-cli %\n", APP_VERSION); return 0; }
        else if a.count && a[0] == #char "-" { print("Unknown option %\n\n%", a, usage); return 2; }
        else if !input.count  input = a;
        else { print("Only one input, please.\n\n%", usage); return 2; }
        i += 1;
    }
    if !input.count { print("%", usage); return 2; }

    started := seconds_since_init();
    bundle, ok, error, source := load_bundle(bundle_path);
    if !ok { print("error: %\n", error); return 1; }
    print("tokipatch-cli %, patch % (%): % sectors\n", APP_VERSION, translation_id_short(*bundle), source, bundle.sectors.count);

    check := check_disc(input, *bundle);
    title, text := describe(*check);
    if check.status != .OK {
        print("error: %\n  %\n", title, text);
        return 1;
    }
    print("Found %\n  % (checked in % ms)\n", title, check.disc.track1_path,
          cast(int) ((seconds_since_init() - started) * 1000));
    if check.bare_bin  print("  note: %\n", text);

    if !output.count  output = default_output_folder(*check.disc);
    output = path_absolute(output);
    problem := check_output_folder(*check.disc, output, force);
    if problem.count { print("error: %\n  %\n", problem, output); return 1; }

    job: Patch_Job;
    job.bundle = *bundle;
    job.disc = check.disc;
    job.output = output;
    print("Writing the English copy to %\n", output);
    start_patch_job(*job);
    last_shown := -1;
    while !patch_job_finished(*job) {
        percent := cast(int) (patch_progress(*job) * 100);
        if percent != last_shown { print("\r  %1%2  ", percent, "%"); last_shown = percent; }
        sleep_milliseconds(20);
    }
    print("\r              \r");
    if job.stage != .DONE { print("error: %\n", job.error); return 1; }
    print("Done in % s.\n", formatFloat(job.seconds, trailing_width = 2, zero_removal = .NO));

    if verify {
        track := path_combine(output, path_name(check.disc.track1_path));
        print("Verifying the whole data track...\n");
        h: Hash_Job;
        h.path = track;
        t0 := seconds_since_init();
        hash_file(*h);
        if !h.ok { print("error: couldn't read %\n", track); return 1; }
        rate := cast(float64) check.disc.track1_size / (1024.0 * 1024.0) / max(seconds_since_init() - t0, 0.001);
        if h.crc == bundle.header.patched_crc {
            print("  OK: CRC32 %, identical to the reference English image (% MB/s)\n",
                  formatInt(h.crc, base = 16, minimum_digits = 8), cast(int) rate);
        } else {
            print("  CRC32 % differs from the reference English image (%).\n",
                  formatInt(h.crc, base = 16, minimum_digits = 8),
                  formatInt(bundle.header.patched_crc, base = 16, minimum_digits = 8));
            src: Hash_Job;
            src.path = check.disc.track1_path;
            hash_file(*src);
            if src.ok && src.crc != bundle.header.original_crc
                print("  Your original differs from the reference dump outside the patched sectors, which explains it.\n");
            else { print("error: the output doesn't match.\n"); return 1; }
        }
    }
    print("Open the .cue file in that folder with your emulator.\n");
    return 0;
}
