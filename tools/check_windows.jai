// Type-checks the Windows programs on another system (a Mac, Linux), without
// building them: the launcher, tokipatch-cli, tkn and the tests. Same as
// `tools/check_os.jai - windows` (tools/check_targets.jai says how).
//
//   arch -x86_64 ~/bin/jai/bin/jai-macos tools/check_windows.jai    (Mac)
//   jai tools/check_windows.jai                                     (Linux)

#load "check_targets.jai";

#run check_systems(.["windows"]);
