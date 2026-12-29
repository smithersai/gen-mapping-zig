//! Run a JSON list of builder operations. Each result is an exact JSON string.
const std = @import("std");
const api = @import("gen_mapping");
const Text = []const u8;

const Step = union(enum) {
    add: struct {
        generated: api.Position,
        original: ?api.Original,
        segment: bool = false,
        maybe: bool = false,
    },
    content: struct { source: Text, value: ?Text },
    ignore: struct { source: Text, value: bool },
};
const Case = struct { options: api.Options, steps: []const Step };

fn run(a: std.mem.Allocator, case: Case) ![]u8 {
    var map = try api.GenMapping.init(a, case.options);
    defer map.deinit();
    for (case.steps) |step| {
        switch (step) {
            .add => |m| {
                if (m.segment) {
                    if (m.maybe) {
                        try map.maybeAddSegment(m.generated, m.original);
                    } else {
                        try map.addSegment(m.generated, m.original);
                    }
                } else if (m.maybe) {
                    try map.maybeAddMapping(m.generated, m.original);
                } else {
                    try map.addMapping(m.generated, m.original);
                }
            },
            .content => |s| try map.setSourceContent(s.source, s.value),
            .ignore => |s| try map.setIgnore(s.source, s.value),
        }
    }
    return map.toEncodedMap(a);
}

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    var in_buf: [4096]u8 = undefined;
    var input = std.Io.File.stdin().readerStreaming(init.io, &in_buf);
    const bytes = try input.interface.allocRemaining(a, .limited(32 << 20));
    const cases = try std.json.parseFromSliceLeaky([]const Case, a, bytes, .{});
    var out_buf: [8192]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &out_buf);
    const w = &output.interface;
    try w.writeByte('[');
    for (cases, 0..) |case, i| {
        if (i != 0) try w.writeByte(',');
        const encoded = try run(init.gpa, case);
        defer init.gpa.free(encoded);
        try std.json.Stringify.value(encoded, .{}, w);
    }
    try w.writeByte(']');
    try w.flush();
}
