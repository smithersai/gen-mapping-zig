const std = @import("std");
const api = @import("root.zig");
const t = std.testing;
const a = t.allocator;
const Text = []const u8;
const p: api.Position = .{ .line = 1, .column = 0 };
const x: api.Original = .{ .line = 1, .column = 0, .source = "x" };

fn check(map: *const api.GenMapping, want: Text) !void {
    const data = try map.toEncodedMap(a);
    defer a.free(data);
    try t.expectEqualStrings(want, data);
}

test "empty options are omitted and arrays are present" {
    var map = try api.GenMapping.init(a, .{ .file = "", .source_root = "" });
    defer map.deinit();
    try map.maybeAddMapping(.{ .line = 50, .column = 0 }, null);
    try check(&map,
        \\{"version":3,"names":[],"sources":[],"sourcesContent":[],"mappings":"","ignoreList":[]}
    );
}

test "copy all strings and serialize a stable snapshot" {
    var file = "a.js".*;
    var name = "foo".*;
    var source = "a.ts".*;
    var content = "a();".*;
    var map = try api.GenMapping.init(a, .{ .file = &file, .source_root = "src" });
    defer map.deinit();
    try map.addMapping(p, .{ .source = &source, .line = 1, .column = 0, .name = &name, .content = &content });
    file[0] = 'b';
    source[0] = 'b';
    name[0] = 'b';
    content[0] = 'b';
    const snapshot = try map.toEncodedMap(a);
    defer a.free(snapshot);
    try map.setSourceContent("a.ts", null);
    try t.expectEqualStrings(
        \\{"version":3,"file":"a.js","names":["foo"],"sourceRoot":"src","sources":["a.ts"],"sourcesContent":["a();"],"mappings":"AAAAA","ignoreList":[]}
    , snapshot);
    try check(&map,
        \\{"version":3,"file":"a.js","names":["foo"],"sourceRoot":"src","sources":["a.ts"],"sourcesContent":[null],"mappings":"AAAAA","ignoreList":[]}
    );
}

test "sort by generated column and keep equal columns in insertion order" {
    var map = try api.GenMapping.init(a, .{});
    defer map.deinit();
    try map.addSegment(.{ .line = 1, .column = 5 }, .{ .line = 0, .column = 0, .source = "later" });
    try map.addMapping(.{ .line = 2, .column = 0 }, x);
    try map.addMapping(.{ .line = 2, .column = 5 }, null);
    try map.addMapping(.{ .line = 2, .column = 5 }, x);
    try check(&map,
        \\{"version":3,"names":[],"sources":["later","x"],"sourcesContent":[null,null],"mappings":";ACAA,KDAA,A,ACAA","ignoreList":[]}
    );
}

test "only explicit setters overwrite content, ignoring preserves source order" {
    var map = try api.GenMapping.init(a, .{});
    defer map.deinit();
    try map.setIgnore("a", false);
    try map.setIgnore("b", true);
    try map.setIgnore("a", true);
    try map.setIgnore("b", true);
    try map.setIgnore("b", false);
    try map.setIgnore("b", true);
    try map.addMapping(p, .{ .source = "b", .line = 1, .column = 0, .content = "ignored", .name = "" });
    try map.setSourceContent("a", "");
    try map.setSourceContent("", "empty key");
    try check(&map,
        \\{"version":3,"names":[],"sources":["a","b",""],"sourcesContent":["",null,"empty key"],"mappings":"ACAA","ignoreList":[0,1]}
    );
}

test "redundant and source-less spans only collapse with the optional methods" {
    var map = try api.GenMapping.init(a, .{});
    defer map.deinit();
    try map.maybeAddMapping(p, x);
    try map.maybeAddSegment(.{ .line = 0, .column = 1 }, .{ .source = "x", .line = 0, .column = 0 });
    try map.addMapping(.{ .line = 1, .column = 2 }, .{ .source = "", .line = 0, .column = 0 });
    try map.maybeAddMapping(.{ .line = 1, .column = 3 }, null);
    try map.maybeAddMapping(.{ .line = 1, .column = 4 }, x);
    try map.addMapping(.{ .line = 1, .column = 4 }, x);
    try check(&map,
        \\{"version":3,"names":[],"sources":["x"],"sourcesContent":[null],"mappings":"AAAA,E,EAAA,AAAA","ignoreList":[]}
    );
}

test "rejected additions leave the builder unchanged and reusable" {
    var map = try api.GenMapping.init(a, .{ .max_lines = 4 });
    defer map.deinit();
    try t.expectError(error.InvalidLine, map.addMapping(.{ .line = 0, .column = 0 }, null));
    try t.expectError(error.InvalidLine, map.addMapping(p, .{ .source = "y", .line = 0, .column = 0 }));
    try t.expectError(error.TooManyLines, map.addSegment(.{ .line = 4, .column = 0 }, null));
    try t.expectError(error.PositionOverflow, map.addSegment(.{ .line = 0, .column = 1 << 31 }, x));
    try t.expectError(error.PositionOverflow, map.addMapping(p, .{ .source = "y", .line = 1, .column = 1 << 31 }));
    try t.expectError(error.InvalidUtf8, map.addMapping(.{ .line = 4, .column = 1 }, .{
        .source = "y",
        .line = 1,
        .column = 1,
        .name = "\xff",
        .content = "undo",
    }));
    try map.addMapping(p, x);
    try check(&map,
        \\{"version":3,"names":[],"sources":["x"],"sourcesContent":[null],"mappings":"AAAA","ignoreList":[]}
    );
}

fn exercise(allocator: std.mem.Allocator) !void {
    var map = try api.GenMapping.init(allocator, .{ .file = "b.js", .source_root = "../src" });
    defer map.deinit();
    try map.addMapping(p, .{ .source = "b", .line = 1, .column = 2, .content = "hello", .name = "title" });
    try map.setIgnore("b", true);
    try map.setSourceContent("b", "world");
    const data = try map.toEncodedMap(allocator);
    defer allocator.free(data);
}

test "clean up after every allocation failure" {
    try t.checkAllAllocationFailures(a, exercise, .{});
}

test "only the preceding position matters for optional insertions" {
    var map = try api.GenMapping.init(a, .{});
    defer map.deinit();
    const y: api.Original = .{ .line = 1, .column = 0, .source = "y" };
    try map.addMapping(.{ .line = 1, .column = 9 }, x);
    try map.maybeAddMapping(p, null);
    try map.maybeAddMapping(.{ .line = 1, .column = 3 }, y);
    try map.maybeAddMapping(.{ .line = 1, .column = 5 }, x);
    try map.maybeAddMapping(.{ .line = 1, .column = 6 }, x);
    try check(&map,
        \\{"version":3,"names":[],"sources":["x","y"],"sourcesContent":[null,null],"mappings":"GCAA,EDAA,IAAA","ignoreList":[]}
    );
    var cursor = x;
    for ([_]u32{ 0, 1, 2, 3, 4 }) |n| {
        switch (n) {
            0 => cursor.line += 1,
            1 => cursor.column += 1,
            2 => cursor.name = "one",
            3 => cursor.name = "two",
            else => cursor.name = null,
        }
        const at: api.Position = .{ .line = 1, .column = 10 + n };
        try map.maybeAddMapping(at, cursor);
        try map.maybeAddMapping(at, cursor);
    }
    try t.expectEqual(8, map.rows.items[0].items.len);
}

test "a rejected name or content update preserves an existing source" {
    var map = try api.GenMapping.init(a, .{});
    defer map.deinit();
    try map.setSourceContent("x", "kept");
    try t.expectError(error.InvalidUtf8, map.setSourceContent("x", "\xff"));
    var invalid = x;
    invalid.name = "\xff";
    try t.expectError(error.InvalidUtf8, map.addMapping(p, invalid));
    try map.addMapping(p, x);
    try check(&map,
        \\{"version":3,"names":[],"sources":["x"],"sourcesContent":["kept"],"mappings":"AAAA","ignoreList":[]}
    );
}

test "check coordinate limits before expanding rows" {
    var map = try api.GenMapping.init(a, .{ .max_lines = std.math.maxInt(u32) });
    defer map.deinit();
    const boundary = std.math.maxInt(i32);
    try map.addMapping(.{ .line = 1, .column = boundary }, .{ .source = "x", .line = boundary + 1, .column = boundary });
    try check(&map,
        \\{"version":3,"names":[],"sources":["x"],"sourcesContent":[null],"mappings":"+/////DA+/////D+/////D","ignoreList":[]}
    );
    try t.expectError(error.PositionOverflow, map.addMapping(p, .{ .source = "x", .line = boundary + 2, .column = 0 }));
    try t.expectError(error.PositionOverflow, map.addSegment(.{ .line = boundary + 1, .column = 0 }, null));
}

test "retry the same addition after each allocation failure" {
    var count: usize = 0;
    while (true) : (count += 1) {
        var failing = t.FailingAllocator.init(a, .{});
        var map = try api.GenMapping.init(failing.allocator(), .{});
        defer map.deinit();
        try map.addMapping(p, x);
        const before = try map.toEncodedMap(a);
        defer a.free(before);
        const next: api.Position = .{ .line = 100, .column = 0 };
        const y: api.Original = .{ .line = 1, .column = 0, .source = "y", .name = "id", .content = "id()" };
        failing.fail_index = failing.alloc_index + count;
        map.addMapping(next, y) catch |err| {
            if (err != error.OutOfMemory) return err;
            try check(&map, before);
            failing.fail_index = std.math.maxInt(usize);
            try map.addMapping(next, y);
            try t.expectEqual(100, map.rows.items.len);
            try t.expectEqual(1, map.rows.items[99].items.len);
            try t.expectEqual(2, map.sources.count());
            continue;
        };
        break;
    }
    try t.expect(count >= 4);
}
