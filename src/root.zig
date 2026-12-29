//! Build an encoded version 3 source map. All inputs are copied as needed.
//! Coordinates count UTF-16 units, independently of the encoding of the text.
const std = @import("std");
const codec = @import("codec");
const Allocator = std.mem.Allocator;
const Text = []const u8;
const Row = std.ArrayList(codec.Segment);
const limit = std.math.maxInt(i32);

pub const Options = struct {
    file: ?Text = null,
    source_root: ?Text = null,
    /// Bound expansion when adding a segment far beyond the current lines.
    max_lines: u32 = 1_000_000,
};

pub const Position = struct { line: u32, column: u32 };
pub const Original = struct {
    source: Text,
    line: u32,
    column: u32,
    name: ?Text = null,
    content: ?Text = null,
};

pub const Error = Allocator.Error || error{
    InvalidUtf8,
    InvalidLine,
    PositionOverflow,
    TooManyLines,
    TooManyEntries,
};

fn copy(a: Allocator, text: Text) Error!Text {
    if (!std.unicode.utf8ValidateSlice(text)) return error.InvalidUtf8;
    return a.dupe(u8, text);
}

fn nonempty(text: ?Text) ?Text {
    const s = text orelse return null;
    return if (s.len == 0) null else s;
}

pub const GenMapping = struct {
    allocator: Allocator,
    file: ?Text,
    root: ?Text,
    max_lines: u32,
    sources: std.array_hash_map.String(?Text) = .empty,
    names: std.array_hash_map.String(void) = .empty,
    ignored: std.ArrayList(u32) = .empty,
    rows: std.ArrayList(Row) = .empty,

    /// The returned builder owns all its storage. Call deinit once.
    pub fn init(a: Allocator, options: Options) Error!GenMapping {
        const file = if (nonempty(options.file)) |s| try copy(a, s) else null;
        errdefer if (file) |s| a.free(s);
        return .{
            .allocator = a,
            .file = file,
            .root = if (nonempty(options.source_root)) |s| try copy(a, s) else null,
            .max_lines = options.max_lines,
        };
    }

    pub fn deinit(self: *GenMapping) void {
        const a = self.allocator;
        if (self.file) |s| a.free(s);
        if (self.root) |s| a.free(s);
        for (self.rows.items) |*row| row.deinit(a);
        self.rows.deinit(a);
        for (self.names.keys()) |name| a.free(name);
        self.names.deinit(a);
        for (self.sources.keys(), self.sources.values()) |key, value| {
            a.free(key);
            if (value) |s| a.free(s);
        }
        self.sources.deinit(a);
        self.ignored.deinit(a);
        self.* = undefined;
    }

    /// Replace embedded content. An empty string and absent content differ.
    pub fn setSourceContent(self: *GenMapping, source: Text, content: ?Text) Error!void {
        if (self.sources.getIndex(source)) |i| {
            const next = if (content) |s| try copy(self.allocator, s) else null;
            const slot = &self.sources.values()[i];
            if (slot.*) |old| self.allocator.free(old);
            slot.* = next;
        } else {
            _ = try self.register(source, content);
        }
    }

    /// Both true and false register the source. A re-added index goes last.
    pub fn setIgnore(self: *GenMapping, source: Text, ignore: bool) Error!void {
        if (self.sources.getIndex(source)) |known| {
            if (std.mem.findScalar(u32, self.ignored.items, @intCast(known))) |at| {
                if (!ignore) _ = self.ignored.orderedRemove(at);
                return;
            }
        }
        if (ignore) try self.ignored.ensureUnusedCapacity(self.allocator, 1);
        const i = try self.register(source, null);
        if (ignore) self.ignored.appendAssumeCapacity(i);
    }

    /// Both lines start at one. Columns start at zero. A null original
    /// marks the start of an unmapped span.
    pub fn addMapping(self: *GenMapping, generated: Position, original: ?Original) Error!void {
        try self.add(generated, original, 1, false);
    }

    /// As above, but suppress redundant adjacent original positions.
    pub fn maybeAddMapping(self: *GenMapping, generated: Position, original: ?Original) Error!void {
        try self.add(generated, original, 1, true);
    }

    /// Lower-level entry point. Both lines and both columns start at zero.
    pub fn addSegment(self: *GenMapping, generated: Position, original: ?Original) Error!void {
        try self.add(generated, original, 0, false);
    }

    /// Suppress redundant positions using zero-based lines and columns.
    pub fn maybeAddSegment(self: *GenMapping, generated: Position, original: ?Original) Error!void {
        try self.add(generated, original, 0, true);
    }

    /// Return an independent JSON snapshot, owned by a. The builder can
    /// be changed or destroyed without affecting this snapshot.
    pub fn toEncodedMap(self: *const GenMapping, a: Allocator) Allocator.Error![]u8 {
        const lines = try a.alloc([]const codec.Segment, self.rows.items.len);
        defer a.free(lines);
        for (lines, self.rows.items) |*line, row| line.* = row.items;
        const encoded = try codec.encode(a, lines);
        defer a.free(encoded);
        return std.json.Stringify.valueAlloc(a, .{
            .version = @as(u32, 3),
            .file = self.file,
            .names = self.names.keys(),
            .sourceRoot = self.root,
            .sources = self.sources.keys(),
            .sourcesContent = self.sources.values(),
            .mappings = encoded,
            .ignoreList = self.ignored.items,
        }, .{ .emit_null_optional_fields = false });
    }

    // Keep source and name indices in registration order, independent of
    // generated positions. Content in a mapping applies on first use only.
    fn register(self: *GenMapping, source: Text, content: ?Text) Error!u32 {
        if (self.sources.getIndex(source)) |i| return @intCast(i);
        const i = self.sources.count();
        if (i > limit) return error.TooManyEntries;
        const a = self.allocator;
        const key = try copy(a, source);
        errdefer a.free(key);
        const value = if (content) |s| try copy(a, s) else null;
        errdefer if (value) |s| a.free(s);
        try self.sources.put(a, key, value);
        return @intCast(i);
    }

    fn registerName(self: *GenMapping, name: Text) Error!i64 {
        if (self.names.getIndex(name)) |i| return @intCast(i);
        const i = self.names.count();
        if (i > limit) return error.TooManyEntries;
        const key = try copy(self.allocator, name);
        errdefer self.allocator.free(key);
        try self.names.put(self.allocator, key, {});
        return @intCast(i);
    }

    fn sameOriginal(self: *const GenMapping, previous: codec.Original, next: Original, base: u32) bool {
        if (next.line - base != previous.line or next.column != previous.column) return false;
        if (!std.mem.eql(u8, self.sources.keys()[@intCast(previous.source)], next.source)) return false;
        const name = nonempty(next.name) orelse return previous.name == null;
        const i = previous.name orelse return false;
        return std.mem.eql(u8, self.names.keys()[@intCast(i)], name);
    }

    fn add(self: *GenMapping, generated: Position, original: ?Original, base: u32, skip: bool) Error!void {
        if (generated.line < base) return error.InvalidLine;
        const index = generated.line - base;
        if (index >= self.max_lines) return error.TooManyLines;
        if (index > limit or generated.column > limit) return error.PositionOverflow;
        const mapped = original != null and original.?.source.len != 0;
        const a = self.allocator;
        const length = self.rows.items.len;
        if (index >= length) {
            if (skip and !mapped) return;
            try self.rows.appendNTimes(a, .empty, index + 1 - length);
        }
        const row = &self.rows.items[index];
        // Reserve the insertion before registering any source. Roll back
        // empty lines if string validation or allocation fails.
        errdefer if (index >= length) {
            row.deinit(a);
            self.rows.shrinkRetainingCapacity(length);
        };
        var at = row.items.len;
        while (at > 0 and row.items[at - 1].generated_column > generated.column) at -= 1;
        const previous = if (at == 0) null else row.items[at - 1].original;
        if (mapped) {
            const o = original.?;
            if (o.line < base) return error.InvalidLine;
            if (o.line - base > limit or o.column > limit) return error.PositionOverflow;
            if (skip and previous != null and self.sameOriginal(previous.?, o, base)) return;
        } else if (skip and previous == null) return;
        try row.ensureUnusedCapacity(a, 1);
        var segment: codec.Segment = .{ .generated_column = generated.column };
        if (mapped) {
            const o = original.?;
            const next_source = self.sources.count();
            const source = try self.register(o.source, o.content);
            errdefer if (source == next_source) {
                const key = self.sources.keys()[source];
                const value = self.sources.values()[source];
                self.sources.orderedRemoveAt(source);
                a.free(key);
                if (value) |s| a.free(s);
            };
            const name = if (nonempty(o.name)) |n| try self.registerName(n) else null;
            segment.original = .{ .source = source, .line = o.line - base, .column = o.column, .name = name };
        }
        row.insertAssumeCapacity(at, segment);
    }
};

test {
    _ = @import("tests.zig");
}
