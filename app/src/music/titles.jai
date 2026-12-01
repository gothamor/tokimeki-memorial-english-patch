// What the Music Player calls each piece. The disc has no song titles, so
// these come from the file names (romanized Japanese: SYUGAKU = shuugaku
// ryokou, the school trip; FUJI_ORG = Fujisaki + orugooru, a music box).
// Names only, no game data. Names are in Japanese order, as in the game.

MUSIC_GROUPS :: string.["Story", "Girls", "School days", "Dates", "Events", "Stage shows", "Minigames", "Streamed", "CD audio", "Narration", "Other"];

Seq_Title :: struct { file: string; title: string; group: string; }

SEQ_TITLES :: Seq_Title.[
    .{"NARR_VOL", "Title",                     "Story"},   // NARR_VOL 0 plays at the title (matched with the PC version's recording)
    .{"INIT_VOL", "Beginnings",                "Story"},
    .{"PRO_VOL",  "Prologue",                  "Story"},
    .{"VISUAL",   "Visual",                    "Story"},
    .{"LASTDATE", "The last date",             "Story"},
    .{"KOKU_VOL", "Confession",                "Story"},

    .{"FUJI_VOL", "Fujisaki Shiori",           "Girls"},
    .{"FUJI_ORG", "Fujisaki Shiori (music box)", "Girls"},
    .{"ASA",      "Asahina Yuko",              "Girls"},
    .{"HIMO",     "Himoo Yuina",               "Girls"},
    .{"KATA",     "Katagiri Ayako",            "Girls"},
    .{"KISA",     "Kisaragi Mio",              "Girls"},
    .{"KIYO",     "Kiyokawa Nozomi",           "Girls"},
    .{"KOSI",     "Koshiki Yukari",            "Girls"},
    .{"MIKI",     "Mikihara Megumi",           "Girls"},
    .{"MIRA",     "Kagami Mira",               "Girls"},
    .{"NIJI",     "Nijino Saki",               "Girls"},
    .{"YUMI_VOL", "Saotome Yumi",              "Girls"},
    .{"TATE",     "Tatebayashi Miharu",        "Girls"},
    .{"YOSI_VOL", "Saotome Yoshio",            "Girls"},
    .{"IJYU_VOL", "Ijuin Rei",                 "Girls"},

    .{"SPRING",   "Spring",                    "School days"},
    .{"SUMMER",   "Summer",                    "School days"},
    .{"AUTUMN",   "Autumn",                    "School days"},
    .{"AUTUMN2",  "Autumn II",                 "School days"},
    .{"WINTER",   "Winter",                    "School days"},
    .{"DAYS",     "Days",                      "School days"},
    .{"CLUB",     "Club",                      "School days"},
    .{"EXAMIN",   "Exams",                     "School days"},
    .{"VAC_HARU", "Spring break",              "School days"},
    .{"VAC_NATU", "Summer vacation",           "School days"},
    .{"VAC_FUYU", "Winter break",              "School days"},
    .{"VAC_HUYU", "Winter break II",           "School days"},

    .{"DATEG",    "Date",                      "Dates"},
    .{"NATURE1",  "Park",                      "Dates"},
    .{"NATURE2",  "Park II",                   "Dates"},
    .{"SHOP",     "Shopping",                  "Dates"},
    .{"TOSHOKAN", "Library",                   "Dates"},
    .{"NEWAGE",   "New Age",                   "Dates"},
    .{"YUUEN",    "Theme park",                "Dates"},
    .{"STUDIUM",  "Stadium",                   "Dates"},
    .{"SUMDATE",  "Summer date",               "Dates"},
    .{"WINDATE",  "Winter date",               "Dates"},
    .{"ENNITI",   "Festival stalls",           "Dates"},
    .{"YUKIGASE", "Snowy day",                 "Dates"},

    .{"GASSYUKU", "Training camp",             "Events"},
    .{"SYUGAKU",  "School trip",               "Events"},
    .{"SCLFEST",  "Culture festival",          "Events"},
    .{"UNDOKAI",  "Sports day",                "Events"},
    .{"UNDOKAI2", "Sports day II",             "Events"},
    .{"SHOGATU",  "New Year",                  "Events"},
    .{"XMAS",     "Christmas",                 "Events"},

    .{"KINTA",    "Kintaro Samurai",           "Stage shows"},
    .{"ROMEO",    "Romeo and Julietta",        "Stage shows"},
    .{"CULTMAN",  "Quiz Squadron Cultman",     "Stage shows"},

    .{"SHOOT",    "Shooter",                   "Minigames"},
    .{"BOSSA",    "Boss A",                    "Minigames"},
    .{"BOSSB",    "Boss B",                    "Minigames"},
    .{"BOSSC",    "Boss C",                    "Minigames"},
    .{"BOSSD",    "Boss D",                    "Minigames"},
    .{"BOSS2",    "Boss II",                   "Minigames"},
    .{"TWIN",     "TwinBee",                   "Minigames"},
    .{"RPG_BTL",  "Battle",                    "Minigames"},
];

seq_entry :: (name: string) -> *Seq_Title {
    for * SEQ_TITLES  if it.file == name  return it;
    return null;
}

seq_group :: (name: string) -> string {
    e := seq_entry(name);
    return ifx e then e.group else "Other";
}

// "Spring 2" for the second of three; the file's own name when unknown.
seq_title :: (name: string, index: s64, count: s64) -> string {
    e := seq_entry(name);
    base := ifx e then e.title else name;
    if count <= 1  return base;
    return tprint("% %", base, index + 1);
}

// BGM378.XA's streams by (file, channel): a name and group, or hidden.
// Streams under 5 seconds aren't extracted at all. Four 9.5-second
// streams on channel 3 are silence. Channel 6's files 8-18 are the
// attract sequence's narrated pieces (files 17 and 18 play in it:
// docs/native-port.md "P5: sound"); the rest measure as stereo music
// without pauses (docs/game-internals.md "Music").
Xa_Title :: struct { file: u8; chan: u8; title: string; hidden: bool; }

XA_TITLES :: Xa_Title.[
    .{1, 3, "", true}, .{2, 3, "", true}, .{5, 3, "", true}, .{6, 3, "", true},
];

xa_title :: (file: u8, chan: u8) -> title: string, group: string, hidden: bool {
    for XA_TITLES  if it.file == file && it.chan == chan  return it.title, "Streamed", it.hidden;
    if chan == 6 && file >= 8 && file <= 18  return tprint("Attract narration %", file - 7), "Narration", false;
    return tprint("Stream %-%", file, chan), "Streamed", false;
}
