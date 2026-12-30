// A short-lived host program. Only app/build.jai invokes it, only on a
// cache miss. Running the supersampling loops natively saves most of a build.
#import "Basic";
#import "String";
#import "File";
#import "Sort";
#load "bake.jai";

main :: () {
    args := get_command_line_arguments();
    root := #filepath;
    gen := tprint("%.build/gen", root);
    if array_find(args, "fonts") {
        if !bake_font_atlas(app_fonts(root), tprint("%/fonts.tkfa", gen))  exit(1);
    }
    if array_find(args, "icons") {
        #if OS == .WINDOWS  ok := make_icon(tprint("%/app.ico", gen));
        else #if OS == .MACOS  ok := make_icns(tprint("%/app.icns", gen));
        else  ok := make_png_icons(gen);
        if !ok  exit(1);
    }
}
