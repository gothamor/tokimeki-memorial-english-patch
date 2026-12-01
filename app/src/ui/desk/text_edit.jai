// Editable text, for the PC side's notepad and the desktop's rename field:
// a caret and a selection, typing and the editing keys (with Shift to
// select, Ctrl for words and the ends), the clipboard, and Windows 95
// Notepad's single level of undo (Undo swaps the last change back and
// forth). The owner lays the text out (te_layout) and draws it.

Text_Edit :: struct {
    text:       [..] u8;      // UTF-8; "\n" line ends when multiline
    caret:      s64;          // byte offsets
    anchor:     s64;          // the selection's other end (== caret: none)
    multiline:  bool;
    max:        s64 = 64 * 1024;
    undo:       [..] u8;
    undo_caret: s64;
    has_undo:   bool;
    typing:     bool;         // the last change was typing: more typing joins it
    changed:    bool;         // edited since the owner last cleared it
    moved:      bool;         // the caret moved: scroll to it
    goal_x:     float = -1;   // Up and Down keep this x
    blink_from: float;
    dragging:   bool;         // selecting with the mouse
    last_click: float;        // for double clicks
}

Te_Line :: struct { start, count: s64; }

te_string :: (e: *Text_Edit) -> string { return string.{e.text.count, e.text.data}; }

te_set :: (e: *Text_Edit, s: string) {
    array_reset_keeping_memory(*e.text);
    for i: 0..min(s.count, e.max) - 1 {
        c := s[i];
        if c == #char "\r"  continue;
        if c == #char "\n" && !e.multiline  continue;
        array_add(*e.text, c);
    }
    e.caret = e.text.count;
    e.anchor = e.caret;
    e.has_undo = false;
    e.typing = false;
}

te_free :: (e: *Text_Edit) {
    array_free(e.text);
    array_free(e.undo);
}

te_has_selection :: (e: *Text_Edit) -> bool { return e.caret != e.anchor; }
te_selection :: (e: *Text_Edit) -> s64, s64 { return min(e.caret, e.anchor), max(e.caret, e.anchor); }
te_selected_text :: (e: *Text_Edit) -> string { a, b := te_selection(e); return slice(te_string(e), a, b - a); }

te_select :: (e: *Text_Edit, anchor: s64, caret: s64) {
    e.anchor = clamp(anchor, 0, e.text.count);
    e.caret = clamp(caret, 0, e.text.count);
    e.moved = true;
    e.blink_from = ui.time;
}

te_select_all :: (e: *Text_Edit) { te_select(e, 0, e.text.count); e.typing = false; }

te_prev :: (e: *Text_Edit, i: s64) -> s64 {
    if i <= 0  return 0;
    i -= 1;
    while i > 0 && (e.text[i] & 0xC0) == 0x80  i -= 1;
    return i;
}

te_next :: (e: *Text_Edit, i: s64) -> s64 {
    n := e.text.count;
    if i >= n  return n;
    i += 1;
    while i < n && (e.text[i] & 0xC0) == 0x80  i += 1;
    return i;
}

is_word_byte :: (c: u8) -> bool { return c >= 0x80 || (c >= #char "0" && c <= #char "9") || (c >= #char "A" && c <= #char "Z") || (c >= #char "a" && c <= #char "z") || c == #char "_" || c == #char "'"; }

te_word_left :: (e: *Text_Edit, i: s64) -> s64 {
    while i > 0 && !is_word_byte(e.text[i - 1])  i -= 1;
    while i > 0 && is_word_byte(e.text[i - 1])  i -= 1;
    return i;
}

te_word_right :: (e: *Text_Edit, i: s64) -> s64 {
    n := e.text.count;
    while i < n && is_word_byte(e.text[i])  i += 1;
    while i < n && !is_word_byte(e.text[i]) && e.text[i] != #char "\n"  i += 1;
    return i;
}

// The word (or the run of other characters) around i, for a double click.
te_word_at :: (e: *Text_Edit, i: s64) -> s64, s64 {
    n := e.text.count;
    if !n  return 0, 0;
    i = clamp(i, 0, n - 1);
    if e.text[i] == #char "\n" && i > 0  i -= 1;
    word := is_word_byte(e.text[i]);
    a, b := i, i;
    while a > 0 && e.text[a - 1] != #char "\n" && is_word_byte(e.text[a - 1]) == word  a -= 1;
    while b < n && e.text[b] != #char "\n" && is_word_byte(e.text[b]) == word  b += 1;
    return a, b;
}

// Before a change: keep what's there for Undo. Typing that follows typing
// is one change, as in Notepad.
te_snapshot :: (e: *Text_Edit, typing: bool) {
    if typing && e.typing && e.has_undo  return;
    array_reset_keeping_memory(*e.undo);
    array_add(*e.undo, ..e.text);
    e.undo_caret = e.caret;
    e.has_undo = true;
    e.typing = typing;
}

// Replaces the selection (or inserts at the caret).
te_replace :: (e: *Text_Edit, s: string, typing := false) {
    a, b := te_selection(e);
    if !s.count && a == b  return;
    n := s.count;
    if e.text.count - (b - a) + n > e.max  return;
    te_snapshot(e, typing);
    old := e.text.count;
    delta := n - (b - a);
    if delta > 0 {
        array_resize(*e.text, old + delta, initialize = false);
        i := old - 1;
        while i >= b { e.text[i + delta] = e.text[i]; i -= 1; }
    } else if delta < 0 {
        for i: b..old - 1  e.text[i + delta] = e.text[i];
        e.text.count = old + delta;
    }
    for 0..n - 1  e.text[a + it] = s[it];
    e.caret = a + n;
    e.anchor = e.caret;
    e.changed = true;
    e.moved = true;
    e.goal_x = -1;
    e.blink_from = ui.time;
}

te_undo :: (e: *Text_Edit) {
    if !e.has_undo  return;
    // Swap: Undo again redoes, as in Windows 95's Notepad.
    current: [..] u8;
    current.allocator = temp;
    array_add(*current, ..e.text);
    caret := e.caret;
    array_reset_keeping_memory(*e.text);
    array_add(*e.text, ..e.undo);
    array_reset_keeping_memory(*e.undo);
    array_add(*e.undo, ..current);
    e.caret = min(e.undo_caret, e.text.count);
    e.anchor = e.caret;
    e.undo_caret = caret;
    e.typing = false;
    e.changed = true;
    e.moved = true;
}

te_copy :: (e: *Text_Edit) {
    if te_has_selection(e)  os_clipboard_set_text(te_selected_text(e));
}

te_cut :: (e: *Text_Edit) {
    if !te_has_selection(e)  return;
    te_copy(e);
    te_replace(e, "");
}

te_paste :: (e: *Text_Edit) {
    clip := os_clipboard_get_text();
    defer free(clip);
    clean: [..] u8;
    clean.allocator = temp;
    for i: 0..clip.count - 1 {
        c := clip[i];
        if c == #char "\t" { for 1..4  array_add(*clean, #char " "); }
        else if c == #char "\n" { if e.multiline  array_add(*clean, c); else array_add(*clean, #char " "); }
        else if c >= 32  array_add(*clean, c);
    }
    te_replace(e, string.{clean.count, clean.data});
}

// The text laid out into lines: wrapped at `width` when multiline, as
// Notepad's word wrap does.
te_layout :: (e: *Text_Edit, width: float, style: Text_Style) -> [..] Te_Line {
    lines: [..] Te_Line;
    lines.allocator = temp;
    s := te_string(e);
    para_start := 0;
    for i: 0..s.count {
        if i < s.count && s[i] != #char "\n"  continue;
        para := slice(s, para_start, i - para_start);
        if !para.count || !e.multiline  array_add(*lines, .{para_start, para.count});
        else te_wrap_paragraph(*lines, s, para_start, para.count, width, style);
        para_start = i + 1;
    }
    return lines;
}

// One paragraph (s[start .. start + count], no "\n") wrapped into lines, in
// one pass. A line breaks at its last space (the space is left out, and
// spaces at a line's end may hang past the edge, as in Notepad), or before
// or after a Japanese character (not before 、。」 and the like). A word
// wider than the whole line breaks between characters.
te_wrap_paragraph :: (lines: *[..] Te_Line, s: string, start: s64, count: s64, width: float, style: Text_Style) {
    end := start + count;
    line := start;
    x := 0.0;                  // the width of s[line .. i]
    prev: u32 = 0;             // the character before i on this line (0: none)
    prev_wide := false;
    brk_end  := -1;            // the last place this line may end,
    brk_next := -1;            // and where the next one then starts
    i := start;
    while i < end {
        cp, n := peek_codepoint(slice(s, i, end - i));
        wide := is_wide_char(cp);
        if cp == #char " " {
            x += char_advance(prev, cp, style);
            if i > line { brk_end = i; brk_next = i + 1; }
            prev = cp;
            prev_wide = false;
            i += n;
            continue;
        }
        if i > line && (wide || prev_wide) && !no_break_before(cp) { brk_end = i; brk_next = i; }
        adv := char_advance(prev, cp, style);
        if x + adv > width && i > line {
            if brk_end > line { array_add(lines, .{line, brk_end - line}); line = brk_next; }
            else              { array_add(lines, .{line, i - line});       line = i; }
            brk_end = -1;
            brk_next = -1;
            // Measure what moved down again, then look at this character once more.
            x = 0;
            prev = 0;
            prev_wide = false;
            j := line;
            while j < i {
                c, m := peek_codepoint(slice(s, j, i - j));
                x += char_advance(prev, c, style);
                prev = c;
                prev_wide = is_wide_char(c);
                j += m;
            }
            continue;
        }
        x += adv;
        prev = cp;
        prev_wide = wide;
        i += n;
    }
    array_add(lines, .{line, end - line});
}

// Kana, kanji, full-width forms and the CJK punctuation: a line may break
// between any two of them.
is_wide_char :: (cp: u32) -> bool {
    return (cp >= 0x2E80 && cp <= 0x9FFF) || (cp >= 0xF900 && cp <= 0xFAFF) || (cp >= 0xFF00 && cp <= 0xFFEF);
}

// Characters a line never starts with (Japanese line-breaking rules, kept short).
no_break_before :: (cp: u32) -> bool {
    if cp == {
      case 0x3001; #through;   // 、
      case 0x3002; #through;   // 。
      case 0xFF0C; #through;   // ，
      case 0xFF0E; #through;   // ．
      case 0x300D; #through;   // 」
      case 0x300F; #through;   // 』
      case 0xFF09; #through;   // ）
      case 0xFF01; #through;   // ！
      case 0xFF1F; #through;   // ？
      case 0x30FC; #through;   // ー
      case 0x2026; #through;   // …
      case 0x3063; #through;   // っ
      case 0x30C3; #through;   // ッ
      case #char "."; #through;
      case #char ","; #through;
      case #char "!"; #through;
      case #char "?"; #through;
      case #char ")";
        return true;
    }
    return false;
}

te_line_of :: (lines: [] Te_Line, i: s64) -> s64 {
    k := 0;
    for lines  if it.start <= i  k = it_index;
    return k;
}

te_line_text :: (e: *Text_Edit, l: Te_Line) -> string { return slice(te_string(e), l.start, l.count); }

// The offset in a line nearest to x (from the line's left edge).
te_offset_at :: (e: *Text_Edit, l: Te_Line, x: float, style: Text_Style) -> s64 {
    t := te_line_text(e, l);
    prev_w := 0.0;
    i := 0;
    while i < t.count {
        after := i + 1;
        while after < t.count && (t[after] & 0xC0) == 0x80  after += 1;   // the whole UTF-8 character
        w := text_width(slice(t, 0, after), style);
        if x < (prev_w + w) / 2  return l.start + i;
        prev_w = w;
        i = after;
    }
    return l.start + t.count;
}

te_x_of :: (e: *Text_Edit, lines: [] Te_Line, i: s64, style: Text_Style) -> float {
    l := lines[te_line_of(lines, i)];
    return text_width(slice(te_line_text(e, l), 0, clamp(i - l.start, 0, l.count)), style);
}

Te_Keys_Result :: struct { enter, escape: bool; }

// The keyboard, while the field has it.
te_keys :: (e: *Text_Edit, width: float, style: Text_Style) -> Te_Keys_Result {
    result: Te_Keys_Result;
    if input.text_count  te_replace(e, string.{input.text_count, input.text.data}, typing = true);
    for k: 0..input.key_count - 1 {
        key := input.keys[k];
        shift := input.shift;
        ctrl := input.ctrl;
        if key != .UP && key != .DOWN  e.goal_x = -1;
        move :: (to: s64) #expand {
            `e.caret = clamp(to, 0, `e.text.count);
            if !`shift  `e.anchor = `e.caret;
            `e.moved = true;
            `e.typing = false;
        }
        if key == {
          case .ENTER;
            if e.multiline  te_replace(e, "\n");
            else result.enter = true;
          case .ESCAPE;    result.escape = true;
          case .TAB;       if e.multiline  te_replace(e, "    ", typing = true);
          case .BACKSPACE;
            if !te_has_selection(e)  e.anchor = ifx ctrl then te_word_left(e, e.caret) else te_prev(e, e.caret);
            te_replace(e, "");
          case .DELETE;
            if !te_has_selection(e)  e.anchor = ifx ctrl then te_word_right(e, e.caret) else te_next(e, e.caret);
            te_replace(e, "");
          case .LEFT;
            if te_has_selection(e) && !shift { a, _ := te_selection(e); move(a); }
            else move(ifx ctrl then te_word_left(e, e.caret) else te_prev(e, e.caret));
          case .RIGHT;
            if te_has_selection(e) && !shift { _, b := te_selection(e); move(b); }
            else move(ifx ctrl then te_word_right(e, e.caret) else te_next(e, e.caret));
          case .HOME; #through;
          case .END; #through;
          case .UP; #through;
          case .DOWN;
            if ctrl && (key == .HOME || key == .END) { move(ifx key == .HOME then 0 else e.text.count); continue; }
            lines := te_layout(e, width, style);
            li := te_line_of(lines, e.caret);
            if key == .HOME  move(lines[li].start);
            else if key == .END  move(lines[li].start + lines[li].count);
            else {
                if e.goal_x < 0  e.goal_x = te_x_of(e, lines, e.caret, style);
                target := li + ifx key == .UP then -1 else 1;
                if target < 0  move(0);
                else if target >= lines.count  move(e.text.count);
                else move(te_offset_at(e, lines[target], e.goal_x, style));
            }
          case .A; if ctrl  te_select_all(e);
          case .C; if ctrl  te_copy(e);
          case .X; if ctrl  te_cut(e);
          case .V; if ctrl  te_paste(e);
          case .Z; if ctrl  te_undo(e);
        }
        e.blink_from = ui.time;
    }
    return result;
}

// The mouse in a text area: a click places the caret (Shift extends the
// selection), a drag selects, a double click selects a word. `origin` is
// where line 0 starts, already scrolled.
te_mouse :: (e: *Text_Edit, area: Rect, lines: [] Te_Line, origin_x: float, origin_y: float, lh: float, style: Text_Style) {
    m_x, m_y := input.mouse_x, input.mouse_y;
    over := !ui.blocked && input.mouse_inside && contains(area, m_x, m_y);
    if over  ui.cursor = .IBEAM;
    hit :: () -> s64 #expand {
        li := clamp(cast(s64) floor((m_y - origin_y) / lh), 0, lines.count - 1);
        return te_offset_at(e, lines[li], m_x - origin_x, style);
    }
    if over && input.mouse_pressed {
        i := hit();
        if ui.time - e.last_click < 0.4 && !input.shift {
            a, b := te_word_at(e, i);
            te_select(e, a, b);
            e.last_click = 0;
            e.dragging = false;
        } else {
            te_select(e, ifx input.shift then e.anchor else i, i);
            e.last_click = ui.time;
            e.dragging = true;
        }
        e.goal_x = -1;
        e.typing = false;
    }
    if e.dragging {
        if !input.mouse_down  e.dragging = false;
        else { e.caret = hit(); e.moved = true; }
    }
    // A right click outside the selection moves the caret there first (as Windows does).
    if over && input.right_pressed {
        i := hit();
        a, b := te_selection(e);
        if i < a || i > b || a == b  te_select(e, i, i);
    }
}

// Draws the lines, the selection behind them and the caret.
te_draw :: (e: *Text_Edit, lines: [] Te_Line, origin_x: float, origin_y: float, lh: float, style: Text_Style, view: Rect, focused: bool) {
    S := ui_scale();
    a, b := te_selection(e);
    for l: lines {
        y := origin_y + it_index * lh;
        if y + lh < view.y  continue;
        if y > view.y + view.h  break;
        t := te_line_text(e, l);
        line_end := l.start + l.count;
        if a != b && b > l.start && a <= line_end {
            x0 := text_width(slice(t, 0, clamp(a - l.start, 0, l.count)), style);
            x1 := text_width(slice(t, 0, clamp(b - l.start, 0, l.count)), style);
            if b > line_end  x1 += 5 * S;   // the line break is selected too
            draw_rect(.{origin_x + x0, y, max(x1 - x0, 1), lh}, ifx focused then Desk.aqua_dark else rgb(0xC9D3DD));
            // The selected part in white over the highlight.
            before := slice(t, 0, clamp(a - l.start, 0, l.count));
            mid := slice(t, before.count, clamp(b - l.start, 0, l.count) - before.count);
            draw_text(before, origin_x, y + (lh - text_line_height(style)) / 2, style);
            sel_style := style;
            if focused  sel_style.color = rgb(0xFFFFFF);
            draw_text(mid, origin_x + x0, y + (lh - text_line_height(style)) / 2, sel_style);
            rest := slice(t, before.count + mid.count, t.count - before.count - mid.count);
            draw_text(rest, origin_x + x0 + text_width(mid, style), y + (lh - text_line_height(style)) / 2, style);
        } else {
            draw_text(t, origin_x, y + (lh - text_line_height(style)) / 2, style);
        }
    }
    blink := reduced_motion || fraction((ui.time - e.blink_from) * 0.9) < 0.55;
    if focused && blink {
        li := te_line_of(lines, e.caret);
        x := origin_x + te_x_of(e, lines, e.caret, style);
        y := origin_y + li * lh;
        draw_rect(.{x, y + 1 * S, 1.6 * S, lh - 2 * S}, Desk.ink);
    }
}
