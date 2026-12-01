// Calculator: Windows 95's standard one. The digits and operators by mouse
// or keyboard (0-9 . + - * / Enter or =, Backspace, Esc clears), memory
// (MC, MR, MS, M+), sqrt, %, 1/x, +/-.

Calc_State :: struct {
    entry:    [32] u8;   // the number being typed
    entry_n:  s64;
    value:    float64;   // what's shown when nothing is being typed
    acc:      float64;   // the left side of the pending operation
    op:       u8;        // + - * / (0: none)
    typing:   bool;
    memory:   float64;
    has_mem:  bool;
    error:    bool;
}

calc_shown :: (c: *Calc_State) -> string {
    if c.error  return "Cannot divide by zero.";
    if c.typing && c.entry_n  return string.{c.entry_n, c.entry.data};
    return calc_format(c.value);
}

calc_format :: (v: float64) -> string {
    if v == floor(v) && abs(v) < 1000000000000000.0  return tprint("%.", cast(s64) v);
    s := tprint("%", formatFloat(v, trailing_width = 10, zero_removal = .YES));
    return s;
}

calc_current :: (c: *Calc_State) -> float64 {
    if c.typing && c.entry_n {
        v, ok := string_to_float64(string.{c.entry_n, c.entry.data});
        return ifx ok then v else 0;
    }
    return c.value;
}

calc_key :: (c: *Calc_State, k: string) {
    if c.error && k != "C" && k != "CE" { return; }
    digit := k.count == 1 && k[0] >= #char "0" && k[0] <= #char "9";
    if digit || k == "." {
        if !c.typing { c.entry_n = 0; c.typing = true; }
        if k == "." { for i: 0..c.entry_n - 1  if c.entry[i] == #char "."  return; if !c.entry_n { c.entry[0] = #char "0"; c.entry_n = 1; } }
        if c.entry_n == 1 && c.entry[0] == #char "0" && digit  c.entry_n = 0;
        if c.entry_n < 20 { c.entry[c.entry_n] = k[0]; c.entry_n += 1; }
        return;
    }
    if k == {
      case "Back"; if c.typing && c.entry_n  c.entry_n -= 1;
      case "CE";   c.entry_n = 0; c.typing = true; c.error = false;
      case "C";    c.* = .{memory = c.memory, has_mem = c.has_mem};
      case "+/-";  c.value = -calc_current(c); c.typing = false;
      case "sqrt"; v := calc_current(c); if v < 0 { c.error = true; return; } c.value = sqrt(v); c.typing = false;
      case "1/x";  v := calc_current(c); if v == 0 { c.error = true; return; } c.value = 1 / v; c.typing = false;
      case "%";    c.value = c.acc * calc_current(c) / 100; c.typing = false;
      case "MC";   c.memory = 0; c.has_mem = false;
      case "MR";   c.value = c.memory; c.typing = false;
      case "MS";   c.memory = calc_current(c); c.has_mem = c.memory != 0;
      case "M+";   c.memory += calc_current(c); c.has_mem = c.memory != 0;
      case "+"; #through;
      case "-"; #through;
      case "*"; #through;
      case "/"; #through;
      case "=";
        v := calc_current(c);
        if c.op && (c.typing || k == "=") {
            if c.op == {
              case #char "+"; c.acc += v;
              case #char "-"; c.acc -= v;
              case #char "*"; c.acc *= v;
              case #char "/"; if v == 0 { c.error = true; return; } c.acc /= v;
            }
        } else c.acc = v;
        c.value = c.acc;
        c.typing = false;
        c.op = ifx k == "=" then 0 else k[0];
    }
}

CALC_KEYS :: string.[
    "MC", "7", "8", "9", "/", "sqrt",
    "MR", "4", "5", "6", "*", "%",
    "MS", "1", "2", "3", "-", "1/x",
    "M+", "0", "+/-", ".", "+", "=",
];

draw_calculator :: (w: *Desk_Win, body: Rect, active: bool) {
    S := ui_scale();
    c := *w.calc;
    draw_rect(body, Desk.face);
    salt := hash_id(tprint("calc%", w.id));
    // The display.
    disp := Rect.{body.x + 10 * S, body.y + 10 * S, body.w - 20 * S, 32 * S};
    draw_field(disp, rgb(0xFFFFFF));
    big := Text_Style.{font = .HEAVY, size = 17 * S, color = Desk.ink};
    shown := calc_shown(c);
    draw_text(shown, disp.x + disp.w - text_width(shown, big) - 8 * S, disp.y + (disp.h - text_line_height(big)) / 2, big);
    // The memory light, Backspace, CE, C.
    y := disp.y + disp.h + 10 * S;
    mem := Rect.{body.x + 10 * S, y, 44 * S, 30 * S};
    draw_bevel(mem, sunken = true);
    if c.has_mem  draw_text_centered("M", mem.x + mem.w / 2, mem.y + 6 * S, Text_Style.{font = .HEAVY, size = 13 * S, color = Desk.ink});
    gap := 6 * S;
    top_w := (body.x + body.w - 10 * S - (mem.x + mem.w + 12 * S) - 2 * gap) / 3;
    tx := mem.x + mem.w + 12 * S;
    for label: string.["Back", "CE", "C"] {
        if calc_button(.{tx, y, top_w, 30 * S}, ifx label == "Back" then "Backspace" else label, rgb(0xC9343E), salt)  calc_key(c, label);
        tx += top_w + gap;
    }
    y += 40 * S;
    // The keypad.
    cols, rows := 6, 4;
    kw := (body.w - 20 * S - (cols - 1) * gap) / cols;
    kh := (body.y + body.h - 10 * S - y - (rows - 1) * gap) / rows;
    for label, i: CALC_KEYS {
        col := i % cols;
        r := Rect.{body.x + 10 * S + col * (kw + gap) + (ifx col > 0 then 6 * S else 0.0), y + (i / cols) * (kh + gap), kw - (ifx col == 0 then 0.0 else 6 * S / (cols - 1)), kh};
        color := ifx col == 0 || label == "=" || (col >= 4 && label != "sqrt" && label != "%" && label != "1/x") then rgb(0xC9343E) else rgb(0x1A66A8);
        if label.count == 1 && label[0] >= #char "0" && label[0] <= #char "9"  color = rgb(0x1A66A8);
        if col == 4  color = rgb(0xC9343E);
        if calc_button(r, label, color, salt)  calc_key(c, label);
    }
    // The keyboard.
    if active && desk.focus == w.id && !menu_is_open() && !desk.modal && ui.time > w.opened_at {
        for i: 0..input.text_count - 1 {
            ch := input.text[i];
            if (ch >= #char "0" && ch <= #char "9") || ch == #char "." || ch == #char "+" || ch == #char "-" || ch == #char "*" || ch == #char "/" || ch == #char "=" || ch == #char "%"
                calc_key(c, tprint("%", string.{1, *ch}));
            if ch == #char "," calc_key(c, ".");
        }
        for k: 0..input.key_count - 1 {
            if input.keys[k] == .ENTER      calc_key(c, "=");
            if input.keys[k] == .BACKSPACE  calc_key(c, "Back");
            if input.keys[k] == .ESCAPE     calc_key(c, "C");
            if input.keys[k] == .DELETE     calc_key(c, "CE");
            if input.keys[k] == .C && input.ctrl { os_clipboard_set_text(calc_shown(c)); }
        }
    }
}

calc_button :: (r: Rect, label: string, color: Color, salt: u64) -> bool {
    S := ui_scale();
    clicked, a := interact(hash_id(label, salt), r, focusable = false);
    down := a.press.value > 0.5;
    draw_bevel(r, sunken = down);
    style := Text_Style.{font = .HEAVY, size = 12.5 * S, color = color};
    push := ifx down then 1 * S else 0.0;
    draw_text_centered(label, r.x + r.w / 2 + push, r.y + (r.h - text_line_height(style)) / 2 + push, style);
    return clicked;
}
