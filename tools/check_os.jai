// Type-checks the programs for other systems without building them
// (tools/check_targets.jai says how):
//
//   jai tools/check_os.jai - windows macos     (from Linux)
//   jai tools/check_os.jai - windows linux     (from a Mac: arch -x86_64 ~/bin/jai/bin/jai-macos ...)
//   jai tools/check_os.jai                     every system but this one
//
// It passes when no line of its output starts with "Error:" (grep -c).

#load "check_targets.jai";

check_from_arguments :: () {
    args := get_build_options().compile_time_command_line;
    systems: [..] string;
    for args  array_add(*systems, it);
    if !systems.count {
        for string.["windows", "macos", "linux"] {
            if (it == "windows" && OS == .WINDOWS) || (it == "macos" && OS == .MACOS) || (it == "linux" && OS == .LINUX)  continue;
            array_add(*systems, it);
        }
    }
    check_systems(systems);
}

#run check_from_arguments();
