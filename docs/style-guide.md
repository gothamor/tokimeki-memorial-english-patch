# Style guide: writing the English

How the English should read. [translation-guide.md](translation-guide.md)
covers how to get text into the game and what the patcher checks; this
guide covers what to write. Every rewrite of an existing line follows it,
and so does every new line.

The target, decided by the user (2026-11-29): **natural and faithful.**
Every line keeps what it says, what it tells the player and how it feels.
The wording, rhythm and line breaks are idiomatic English, and each
character sounds like herself. Japanese honorifics stay.

## Why the old English reads dry

Most of it was written under limits that are gone now: 28 monospaced
cells per line, the Japanese line count, every byte inside its own file.
It shows. Measured over the 31,310 dialogue strings on 2026-11-29:

- 75% of the strings whose lines are free still break exactly where the
  Japanese did, so sentences come out in short, choppy pieces
  ("Oh,⏎I'd better go...");
- 21% have `...`, 5% a stutter ("I-is that so?");
- "huh" 1,167 times, "well then" 710, "I see" 491, "excuse me" 199,
  "is that so" 123, "it seems" 97;
- the translation memory gave identical Japanese identical English
  everywhere, so a stock line sounds the same from every girl in every
  mood;
- lines were cut to fit ("Not good, not bad, huh." for a "neither poison
  nor medicine" idiom).

The prologue and Yuko's dates are closest to the target.

## Principles

1. **Translate what the line does in the scene, not its words.** Read the
   whole exchange first (`tools/scene_script.py` prints a file in play
   order with speakers). Ask: what does she mean, what does she want, how
   does she feel, what would a person say here in English?
2. **Keep everything the line carries:** facts (dates, places, hobbies,
   what she likes and dislikes), the joke, the mood, who is polite to
   whom, the player's options and their tone. Don't add facts, jokes or
   feelings that aren't there.
3. **Write English sentences, not Japanese lines.** Japanese breaks a
   string into display lines after a clause, for its own rhythm. In
   strings whose lines are free (most dialogue, `tokipatch/timing.py`)
   write the sentence on one line and let the patcher wrap it. Break by
   hand only for effect: a pause, a beat before a punchline, a new
   thought. In strings with fixed lines (choices and replies, the
   prologue, the phone, the EXE, the ending and epilogue until they are
   freed) you must keep the line count: then make each line a natural
   chunk of the sentence, not a word-for-word copy of the Japanese line.
4. **Use the room.** Most files have 20–60% of their space free
   (`tools/dialogue_budget.py`). A line may be longer than its Japanese if
   that's what natural English needs. Don't pad, though: spoken English
   is short. The string bank is shared by the whole game; use it only for
   real overflow (translation-guide "The string bank").
5. **Same Japanese doesn't mean same English.** A stock reply can read
   differently for Yukari and Yuko, or when she's pleased and when she's
   annoyed. Where the context really is identical (the date-start lines
   every girl shares), translate identically so `share_identical` can
   store it once.

## Punctuation and rhythm

- **Ellipses.** Japanese uses `…` for every pause, hesitation and trailing
  off. In English `...` means hesitation, so used everywhere it makes
  every character sound unsure. Keep `...` where someone really trails
  off or can't finish ("I just thought... never mind."). Otherwise use a
  period, a comma, `!` or `?`. A line that is only a pause (`……`) stays
  Japanese (the patcher keeps it).
- **Interruptions:** a long dash `—` once the font has it (Phase 0 of the
  rewrite plan); until then `-` ("Wait, that's not-").
- **Stutters** ("I-I..."): only for real fluster or shock, about once a
  scene at most. Megumi stutters more than most; Mira and Yuina almost
  never.
- **`!`:** Japanese often has none where English would. Use it where the
  voice is excited (Yuko, Yumi, Saki cheering), not on every line.
- **Interjections:** えっ, あっ, ねぇ, あの, まぁ, ほら, よし, さあ start
  half the strings. Vary or drop them: えっ can be "Huh?", "What?",
  "Wait,", "Me?", or nothing; あっ can be "Oh!", "Ah," or nothing; ねぇ is
  "Hey," or "Say,", often nothing; さあ is "Come on," / "Okay,"; よし is
  "Right," / "Okay," / "All right!". Don't start three strings in a row
  with "Oh".
- **Sentence-final particles** (ね, よ, わ, ぜ, かしら, の, っしょ, じゃん)
  carry tone, not words. ね asks for agreement or softens; English does
  that with word choice, a question tag only sometimes ("right?",
  "isn't it?"). Don't turn every ね into "huh" or every よ into "you
  know".
- **Contractions** everywhere in speech ("I'm", "don't", "let's"), except
  where a voice is formal on purpose (Yukari, Ijuin's grand speeches,
  teachers' announcements).

## Set phrases

These have no one translation. Pick by who says it, to whom, and when.

| Japanese | Don't default to | Say, depending on the scene |
|---|---|---|
| よろしくお願いします | "I'm in your hands", "Please treat me well" | "Nice to meet you." (introductions), "Thanks in advance.", "Let's do our best.", "I'm counting on you.", "Shall we?" (before a dance), "Take care of her." |
| 失礼します / 失礼するよ | "Excuse me", "If you'll excuse me" | "I'll be going.", "See you.", "Bye now." Ijuin may keep "If you'll excuse me" as pomp; entering a room: "Sorry to bother you." |
| そうなんだ / そうですか | "Is that so", "I see" | "Oh, really?", "Huh.", "Oh yeah?", "Wow.", "Got it." |
| なるほど | "I see" | "Makes sense.", "Ah, okay.", "So that's it." |
| それじゃ / じゃあ / では | "Well then" | "Okay,", "So,", "Right,", "Then", or nothing. Leaving: "See you!", "Bye!" |
| すみません / ごめんなさい | "Excuse me" | "Sorry.", "I'm sorry.", "Um, sorry," (getting attention) |
| お疲れ様 | "Good work" every time | "Good job today.", "You must be tired.", "Nice work.", "Thanks for today." |
| いただきます | "Let's eat" | "Thanks for the food!", "Time to dig in." |
| ありがとう、嬉しい | "Thank you. I'm happy." | "Thanks, I love it!", "That makes me really happy." |
| 頑張って / 頑張ろう | "Do your best" every time | "Good luck!", "You can do it!", "Hang in there.", "Let's give it our all." |
| 楽しかった | "It was fun" | "I had a great time.", "That was really fun." |
| 待った？ — 今来たところ | — | "Did I keep you waiting?" — "Nah, I just got here." |
| ということを聞き出した (hobby notes) | "Found out that..." | "Found out she loves...", "Learned that she..." (keep it short and even: these are the player's notes) |
| ～かな | "I wonder" every time | "Maybe...", "I guess", "Should I...?" |
| ～らしい / ～ようだ | "It seems" | "Looks like", "Apparently", "I guess", or just say it |

## Honorifics and names

The user's decision (2026-11-29): **keep honorifics.**

- Keep the suffix the Japanese uses on a name: Kisaragi-san, Yoshio-kun,
  Yumi-chan, Rei-sama, Saotome-senpai. Keep the name the character uses:
  family name with さん means family name with "-san", a given name means a
  given name.
- **`{G}` and `{P}` carry their suffix already.** The game builds them:
  `{G}` (the girl's name as the player says it) is family name + "-san"
  (Kisaragi-san), Shiori bare, Yumi-chan; `{P}` (the player's name as a
  girl says it) is his name + "-kun" (Yumi: "-san"). Never write a suffix
  after `{G}` or `{P}`. Speaker labels are the bare family name, as in
  the Japanese (Fujisaki, Kisaragi, Himoo; the user's decision,
  2026-11-29), so a label can differ from the name in the line. (Until
  the name-forms change lands, the English build still shows given names
  and Japanese 君/さん; write lines for the new forms.)
- Kinship and titles: お兄ちゃん (Yumi to Yoshio) is "big bro"; 先生 is
  "Sensei" when it's a form of address and "teacher" otherwise; 部長 is
  "the captain"/"Captain"; お父様 "Father"; 神様 "God" or "the gods"
  (New Year's fortunes). A bare あなた/君 is "you", not "dear".
- Full names in narration, lists and the epilogue stay in Western order
  ("Shiori Fujisaki"), as the name tables and epilogue already have them.
- Drop a literal suffix only when it would read wrong in English (a shop
  clerk, お客さん "sir").

## Choices and replies

- **Keep each option's tone.** The game scores options. A rude option
  stays rude, a joke stays a joke, a flirty one stays flirty, a wishy-washy
  one stays wishy-washy. Make the difference as clear in English as it is
  in Japanese.
- Keep the option count and order (`{q}`), and `{n}` runs exactly where
  they are (the patcher enforces both). A reply's options answer the
  options of the choice in the same order: read them side by side.
- Options are short spoken lines from the player: no "I say that..."
  framing.

## Kinds of line

- **The player** (『』 lines, thoughts) is an ordinary high-school boy:
  casual, a bit awkward around girls, wry in his thoughts. He's the
  player's voice, so keep him plain: no strong slang, no catchphrases.
- **Thoughts** (code `06`/`04`): the game draws the brackets. End with `)`
  only where the Japanese ends with `）` (the patcher enforces it).
  Thoughts are short and private: "(She's really into this.)", not
  "(It seems that she is enjoying this.)".
- **Narration** (`07`): plain past or present, short.
- **Sounds** (`07`/`10`): short English sound words: "Click.", "Ring,
  ring.", "Thud!", "Knock, knock." No asterisks (not in the font).
- **Speaker labels in a string** (`{>Capt}`, `{-???}`): at most the
  token's letters (translation-guide).

## Voices

Written from the girls' Japanese lines (pronouns, sentence endings, pet
phrases). Read a girl's already-rewritten files before writing her. A
voice is mostly rhythm and word choice, not catchphrases: don't paste the
pet phrase into every line.

**Shiori Fujisaki** (詩織). The childhood friend next door, perfect
student. Warm, polite in plain form (ね, よね, かしら now and then), never
rude, a little reserved with the player when he's not doing well. Gentle
teasing at most. *"That koala was so cute, wasn't it?" "I had a really
nice time today. Ask me again sometime, okay?"*

**Yuko Asahina** (夕子). Trend-chasing party girl. Fast, slangy (超, っしょ,
じゃん, むかつく, ちょむかーっ), always late, always has a new place to
go. Casual English slang that won't date too badly: "super", "totally",
"ugh", "c'mon". *"Ugh, the train was packed, sorry!" "Sooo not fair!"*

**Yukari Koshiki** (ゆかり). The slow, gracious daughter of an old family.
Very polite (ですねぇ, ございます, 参りましょう), long vowels, delayed
reactions, never in a hurry. Full words, no contractions, a soft
old-fashioned charm, never stiff. *"My, how lovely it is here." "Shall we
be going, then?"*

**Mira Kagami** (魅羅). The self-adoring beauty with a fan club. Haughty
feminine speech (わ, のよ, かしら), "ho-ho-ho" laugh, calls the player
貴方. Grand, theatrical, condescending, with a soft spot she hides.
*"Naturally. Nothing here could compete with my beauty." "Oh-ho-ho-ho!"*

**Yuina Himoo** (結奈). Science-club genius planning world domination.
Clipped, commanding, cold (わ, のよ, ～しなさい); treats the player as a
lab assistant or subject. Short declarative sentences, scientific words,
dry wit. Rarely flustered, and funny when she is. *"Hmph. A waste of
electricity." "You'll assist me. That isn't a request."*

**Ayako Katagiri** (彩子). Free-spirited art-club girl who sprinkles
English into her Japanese (サンキュー、ありがとう; ザッツソービューティフル).
The joke is the language switch, which English can't copy word for word:
keep her English phrase, and make the echo a romanized Japanese word or a
flourish of her own ("Thank you, arigato!", "That's so beautiful. Like a
painting!"), never a flat repeat ("Thank you, thanks."). Breezy, artsy,
confident. *"Good timing! I just got here myself."*

**Mio Kisaragi** (未緒). Literature club, frail health, loves books. Polite
(です/ます), quiet, thoughtful, apologetic, a bit formal for her age.
Gentle, complete sentences; literary when it fits. *"I often read in this
park when it's cool out." "I'm sorry, I got a little dizzy."*

**Nozomi Kiyokawa** (望). Swimming-club star, tomboy. Boyish speech (ぜ,
だろ, sometimes あたし), direct, competitive, embarrassed by anything
girly. Short, punchy, sporty. *"Let's hit the slopes!" "Wh-what? Don't
call me cute!"*

**Megumi Mikihara** (愛). Shiori's shy friend, loves her dog Muku. Very
timid (あの…, は、はい…, polite です), speaks little, hesitates. This is
the one voice where `...` and a stutter fit often, but keep them readable.
*"Um... it's a little embarrassing, being alone together..."*

**Saki Nijino** (沙希). Devoted to the sports clubs (manager-type), loves
cooking, believes in guts (根性) and effort. Cheerful, encouraging, warm
(よ, わ, ね). *"Great play today! I knew you could do it!"*

**Yumi Saotome** (優美). Yoshio's little sister, a year younger. Bubbly,
childish, refers to herself as Yumi (優美), drawn-out endings (ー). In
English she says "Yumi" for "I" where the Japanese has 優美 (and keep it
there only, so it stays a quirk), lots of energy. *"Yumi couldn't see a
thing in there!" "That was super fun!"*

**Miharu Tatebayashi** (見晴). The mystery girl who keeps bumping into the
player. Sweet, polite, a little sly.

**Yoshio Saotome** (好雄). The player's best friend and girl-info source.
Laddish, casual (お前, だぜ, よぉ), teasing, nosy, loyal. *"Hey, what's
with the long face?" "You know Kiyokawa-san can't stand you, right?"*

**Rei Ijuin** (レイ). The chairman's grandson. Pompous (僕, 君, ～たまえ,
庶民 "commoner"), "ha-ha-ha-ha!" laugh, grand gestures, never admits a
weakness. Formal and theatrical, with "commoner" as his insult. *"Do help
yourself to a feast no commoner could dream of." "Ha-ha-ha-ha! Until
next time."*

**Teachers, clerks, announcers:** neutral and polite; announcements in
announcement English ("This concludes today's screenings.").

## Glossary

The translation files are the source of truth for names; reuse these:

- School: Kirameki High (私立きらめき高校), the legendary tree (伝説の樹),
  the culture festival, sports day, the school trip, the training camp.
- Clubs (`clubs.json`): Soccer, Tennis, Basketball, Band, Literature,
  Swimming, Drama, Science, Art, Baseball, Computer; None. "the
  ___ Club" in sentences.
- Places: the names in `date_shared.json` (DATE.EXN place names) and
  `date_banners.json` (Kirameki Park, Theme Park, ...). Use the same name
  in dialogue as on the banner.
- 植物園 is "the botanic garden" (the place-name table's word). 国立
  (競技場) is "the National Stadium" for the place and "Nationals" where
  it means reaching the national tournament.
- Inserted words: `{S}`, `{O}`, `{W}`, `{A}`, `{M}` insert a place,
  present, club, destination or meeting place; check how each reads in a
  sentence ("the Theme Park" vs "Theme Park") against its table before
  writing the words around it.

## Checklist for a rewritten file

1. Read it in play order (`tools/scene_script.py`), with the voice sheet.
2. Every line: meaning, facts, mood, politeness, name codes kept; choice
   options keep their tone and order.
3. Lines free → written as sentences, hand breaks only for effect.
4. `...`, stutters, "huh", stock phrases: each one earns its place
   (`tools/style_lint.py`).
5. `python tools/draft.py --check translation/<file>.json`: 0 problems;
   the block packs without more than its share of the bank.
6. A second reader checks the Japanese against the English for drift.
   What batch 2's readers caught (2026-11-29), so watch for it: an English
   set phrase that flips a kind line's tone ("Sorry I asked" for "sorry I
   brought you here"); a hedge made into a fact (だろう, らしい: "it must
   hurt", not "it hurts"); small qualifiers dropped when a line is
   shortened (変な "weird", 最近 "lately"); a pronoun that could point at
   the wrong thing; "promised to someone" (reads as engaged) for "I have
   plans with someone".
7. Spot-check one or two scenes on screen (`tools/emu/scene.py`).
