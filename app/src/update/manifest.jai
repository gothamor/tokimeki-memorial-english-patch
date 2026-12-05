// The update manifest (update.jai): reading and checking it, and comparing
// versions. No UI and no system calls, so app/tests/update_test.jai loads
// it with ed25519.jai alone.

Update_Manifest :: struct {
    version: string;
    tag:     string;
    file:    string;   // "" when the release has nothing for this system
    size:    s64;
    sha256:  string;   // lower-case hex
}

// Checks a manifest's signature and reads it. The strings are in temporary
// storage; error is "" when it's good.
update_read_manifest :: (text: string, public_key_hex: string, platform: string) -> Update_Manifest, error: string {
    m: Update_Manifest;
    MARKER :: "\nsignature=";
    i := find_index_from_right(text, MARKER);
    if i < 0  return m, "the update information isn't signed";
    body := slice(text, 0, i + 1);
    signature: [64] u8;
    key: [32] u8;
    if !hex_to_bytes(trim(slice(text, i + MARKER.count, text.count - i - MARKER.count)), signature)
        return m, "the update information's signature is damaged";
    if !hex_to_bytes(public_key_hex, key)  return m, "the app's update key is damaged";
    message: [] u8;
    message.data = body.data;
    message.count = body.count;
    if !ed25519_verify(key, message, signature)  return m, "the update information's signature doesn't match";

    format, package: string;
    for line: split(body, "\n",, temp) {
        l := trim(line);
        if !l.count || l[0] == #char "#"  continue;
        eq := find_index_from_left(l, #char "=");
        if eq <= 0  continue;
        name := slice(l, 0, eq);
        value := slice(l, eq + 1, l.count - eq - 1);
        if name == "format"        format = value;
        else if name == "version"  m.version = value;
        else if name == "tag"      m.tag = value;
        else if name == platform   package = value;
    }
    if format != "1"  return m, "the update information is in a newer format: download the new version from the releases page";
    if !update_safe_name(m.version) || !update_safe_name(m.tag)  return m, "the update information is damaged";
    if package.count {
        parts := split(package, " ",, temp);
        if parts.count != 3  return m, "the update information is damaged";
        size, size_ok := string_to_int(parts[1]);
        if !update_safe_name(parts[0]) || !size_ok || size <= 0 || parts[2].count != 64  return m, "the update information is damaged";
        digest: [32] u8;
        if !hex_to_bytes(parts[2], digest)  return m, "the update information is damaged";
        m.file = parts[0];
        m.size = size;
        m.sha256 = to_lower_copy(parts[2],, temp);
    }
    return m, "";
}

// a > b, comparing dot-separated numbers ("1.10" > "1.9" > "1.0").
update_version_newer :: (a: string, b: string) -> bool {
    pa := split(a, ".",, temp);
    pb := split(b, ".",, temp);
    for 0..max(pa.count, pb.count) - 1 {
        x := ifx it < pa.count then string_to_int(pa[it]) else 0;
        y := ifx it < pb.count then string_to_int(pb[it]) else 0;
        if x != y  return x > y;
    }
    return false;
}

update_safe_name :: (s: string) -> bool {
    if !s.count || s[0] == #char "."  return false;
    for 0..s.count - 1 {
        c := s[it];
        if !((c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9") || c == #char "." || c == #char "_" || c == #char "-")  return false;
    }
    return true;
}

hex_to_bytes :: (hex: string, out: [] u8) -> bool {
    if hex.count != out.count * 2  return false;
    digit :: (c: u8) -> s64 {
        if c >= #char "0" && c <= #char "9"  return c - #char "0";
        if c >= #char "a" && c <= #char "f"  return c - #char "a" + 10;
        if c >= #char "A" && c <= #char "F"  return c - #char "A" + 10;
        return -1;
    }
    for 0..out.count - 1 {
        hi, lo := digit(hex[2 * it]), digit(hex[2 * it + 1]);
        if hi < 0 || lo < 0  return false;
        out[it] = cast(u8) (hi * 16 + lo);
    }
    return true;
}
