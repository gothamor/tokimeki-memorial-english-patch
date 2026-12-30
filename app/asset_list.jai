// Used by the launcher build, the compiled baker and the type checker.
Font_Spec :: struct {
    file: string;
    sets: [] string;
}

app_fonts :: (root: string) -> [] Font_Spec {
    fonts := NewArray(3, Font_Spec);
    fonts[0] = .{tprint("%assets/fonts/MPLUSRounded1c-Regular.subset.ttf", root),   .["ascii", "latin1", "punct"]};
    fonts[1] = .{tprint("%assets/fonts/MPLUSRounded1c-Bold.subset.ttf", root),      .["ascii", "latin1", "punct", "kana", "kanji"]};
    fonts[2] = .{tprint("%assets/fonts/MPLUSRounded1c-ExtraBold.subset.ttf", root), .["ascii", "punct", "kana", "kanji"]};
    return fonts;
}

LINUX_ICON_SIZES :: s32.[16, 24, 32, 48, 64, 128, 256, 512];
