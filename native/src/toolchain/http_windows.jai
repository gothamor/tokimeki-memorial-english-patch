// HTTPS GET with an optional byte range, through the OS's WinHTTP. Used
// only to fetch the build tools. Redirects (GitHub's release downloads go
// to another host) are followed by WinHTTP.

#scope_file
winhttp :: #system_library "winhttp";

HINTERNET :: *void;
WinHttpOpen :: (agent: *u16, access_type: u32, proxy: *u16, bypass: *u16, flags: u32) -> HINTERNET #foreign winhttp;
WinHttpConnect :: (session: HINTERNET, server: *u16, port: u16, reserved: u32) -> HINTERNET #foreign winhttp;
WinHttpOpenRequest :: (connect: HINTERNET, verb: *u16, object: *u16, version: *u16, referrer: *u16, accept: **u16, flags: u32) -> HINTERNET #foreign winhttp;
WinHttpSendRequest :: (request: HINTERNET, headers: *u16, headers_length: u32, optional: *void, optional_length: u32, total_length: u32, user_context: u64) -> s32 #foreign winhttp;
WinHttpReceiveResponse :: (request: HINTERNET, reserved: *void) -> s32 #foreign winhttp;
WinHttpQueryHeaders :: (request: HINTERNET, info_level: u32, name: *u16, buffer: *void, buffer_length: *u32, index: *u32) -> s32 #foreign winhttp;
WinHttpQueryDataAvailable :: (request: HINTERNET, available: *u32) -> s32 #foreign winhttp;
WinHttpReadData :: (request: HINTERNET, buffer: *void, to_read: u32, read: *u32) -> s32 #foreign winhttp;
WinHttpCloseHandle :: (handle: HINTERNET) -> s32 #foreign winhttp;
WinHttpSetTimeouts :: (handle: HINTERNET, resolve: s32, connect: s32, send: s32, receive: s32) -> s32 #foreign winhttp;

WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY :: 4;
WINHTTP_FLAG_SECURE                 :: 0x0080_0000;
WINHTTP_QUERY_STATUS_CODE           :: 19;
WINHTTP_QUERY_FLAG_NUMBER           :: 0x2000_0000;
#scope_export

// Split "https://host/path" into host and path.
split_https_url :: (url: string) -> host: string, path: string, ok: bool {
    PREFIX :: "https://";
    if !begins_with(url, PREFIX)  return "", "", false;
    rest := slice(url, PREFIX.count, url.count - PREFIX.count);
    slash := find_index_from_left(rest, #char "/");
    if slash <= 0  return "", "", false;
    return slice(rest, 0, slash), slice(rest, slash, rest.count - slash), true;
}

// GET `count` bytes starting at `offset` (count 0: the whole body) into
// `out`, which must be large enough. `progress` is called with bytes read;
// returning false stops the download.
http_get :: (url: string, out: [] u8, offset: s64 = 0, count: s64 = 0, progress: (done: s64, data: *void) -> bool = null, progress_data: *void = null) -> got: s64, error: string {
    host, path, ok := split_https_url(url);
    if !ok  return 0, tprint("not an https URL: %", url);

    session := WinHttpOpen(utf8_to_wide("TokimekiNative/0.1",, temp), WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, null, null, 0);
    if !session  return 0, tprint("Couldn't start WinHTTP: %", os_error_string());
    defer WinHttpCloseHandle(session);
    WinHttpSetTimeouts(session, 30000, 30000, 30000, 60000);
    connect := WinHttpConnect(session, utf8_to_wide(host,, temp), 443, 0);
    if !connect  return 0, tprint("Couldn't connect to %: %", host, os_error_string());
    defer WinHttpCloseHandle(connect);
    request := WinHttpOpenRequest(connect, utf8_to_wide("GET",, temp), utf8_to_wide(path,, temp), null, null, null, WINHTTP_FLAG_SECURE);
    if !request  return 0, tprint("Couldn't open the request: %", os_error_string());
    defer WinHttpCloseHandle(request);

    headers: *u16;
    headers_length: u32;
    if count {
        h := utf8_to_wide(tprint("Range: bytes=%-%\r\n", offset, offset + count - 1),, temp);
        headers = h;
        headers_length = 0xFFFF_FFFF;   // -1: NUL-terminated
    }
    if !WinHttpSendRequest(request, headers, headers_length, null, 0, 0, 0)  return 0, tprint("Download failed: %", os_error_string());
    if !WinHttpReceiveResponse(request, null)  return 0, tprint("Download failed: %", os_error_string());

    status: u32;
    size := cast(u32) size_of(u32);
    WinHttpQueryHeaders(request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, null, *status, *size, null);
    expected: u32 = ifx count then cast(u32) 206 else 200;
    if status != expected  return 0, tprint("The server answered % (expected %) for %", status, expected, url);

    got: s64 = 0;
    while true {
        available: u32;
        if !WinHttpQueryDataAvailable(request, *available)  return got, tprint("Download failed: %", os_error_string());
        if !available  break;
        if got + available > out.count  return got, "The server sent more data than expected";
        read: u32;
        if !WinHttpReadData(request, out.data + got, available, *read)  return got, tprint("Download failed: %", os_error_string());
        if !read  break;
        got += read;
        if progress && !progress(got, progress_data)  return got, "Cancelled";
    }
    return got, "";
}
