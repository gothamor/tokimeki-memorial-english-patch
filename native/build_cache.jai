// Build-time only. Include output contents so an interrupted bake, a
// type-check placeholder or a locally damaged file cannot be a cache hit.
Hash :: #import "Hash";

asset_fingerprint :: (paths: [] string, recipe: string) -> string {
    hash := Hash.fnv1a_hash(recipe.data, recipe.count);
    for path: paths {
        data, ok := read_entire_file(path, log_errors = false);
        if !ok || !data.count  return "";
        defer free(data.data);
        hash = Hash.fnv1a_hash(path.data, path.count, hash);
        hash = Hash.fnv1a_hash(cast(u64) data.count, hash);
        hash = Hash.fnv1a_hash(data.data, data.count, hash);
    }
    return tprint("%", hash);
}

assets_current :: (stamp: string, key: string, outputs: [] string) -> bool {
    if !key.count  return false;
    saved, ok := read_entire_file(stamp, log_errors = false,, temp);
    if !ok || !saved.count  return false;
    return saved == asset_fingerprint(outputs, key);
}

record_assets :: (stamp: string, key: string, outputs: [] string) -> bool {
    if !key.count  return false;
    signature := asset_fingerprint(outputs, key);
    if !signature.count  return false;
    return write_entire_file(stamp, signature);
}
