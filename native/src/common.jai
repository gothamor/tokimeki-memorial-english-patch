// Everything the native port's programs share: imports and sources.
// Loaded by tkn.jai and the tests. The launcher (app/src/gui.jai) loads
// port.jai itself, next to its own copies of the shared app files.

#import "Basic";
#import "String";
#import "File";
#import "File_Utilities";
#import "Thread";
#import "Atomics";
#import "Hash_Table";
#import "Sort";
#import "Process";
#import "System";
#if OS == .WINDOWS {
    #import "Windows";
    #import "Windows_Utf8";
    #import "d3d11"()(INCLUDE_DEBUG_BINDINGS = false);
    #import "dxgi";
    #load "../../app/src/platform/files_windows.jai";
} else #if OS == .MACOS {
    #import "POSIX";
    #load "../../app/src/platform/objc.jai";
    #load "../../app/src/platform/files_posix.jai";
} else #if OS == .LINUX {
    #import "POSIX";
    #load "../../app/src/platform/files_posix.jai";
} else {
    #assert false "Windows, macOS or Linux";
}
#load "../../app/src/patch/patch.jai";
#load "../../app/src/render/png.jai";
#load "port.jai";
