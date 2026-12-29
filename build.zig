const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const lib = b.addModule("gen_mapping", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const options = .{ .target = target, .optimize = optimize };
    lib.addImport("codec", b.dependency("codec", options).module("sourcemap_codec"));
    const tests = b.addTest(.{ .root_module = lib });
    b.step("check", "Type-check tests for the target").dependOn(&tests.step);
    b.step("test", "Run unit tests").dependOn(&b.addRunArtifact(tests).step);

    const demo = b.addExecutable(.{
        .name = "gen_mapping-demo",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/demo.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "gen_mapping", .module = lib }},
        }),
    });
    b.installArtifact(demo);
    b.step("example", "Generate an encoded map").dependOn(&b.addRunArtifact(demo).step);

    const runner = b.addExecutable(.{
        .name = "gen_mapping-batch",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/parity.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "gen_mapping", .module = lib }},
        }),
    });
    const compare = b.addSystemCommand(&.{ "node", "tests/parity.mjs" });
    compare.addArtifactArg(runner);
    b.step("parity", "Compare source maps with npm").dependOn(&compare.step);
}
