const std = @import("std");
const api = @import("gen_mapping");

pub fn main(init: std.process.Init) !void {
    var map = try api.GenMapping.init(init.gpa, .{ .file = "out.js" });
    defer map.deinit();
    try map.setSourceContent("a.ts", "x()");
    try map.addMapping(.{ .line = 1, .column = 0 }, .{
        .source = "a.ts",
        .line = 1,
        .column = 0,
        .name = "x",
    });
    const data = try map.toEncodedMap(init.gpa);
    defer init.gpa.free(data);
    std.debug.print("{s}\n", .{data});
}
