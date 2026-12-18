const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const jit = b.addModule("jit", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .link_libc = true,
    });
    jit.linkSystemLibrary("gccjit", .{});

    const crti_path = std.mem.trim(u8, b.run(&.{ "sh", "-c", "dirname \"$(gcc -print-file-name=crti.o)\"" }), "\n\r ");
    const options = b.addOptions();
    options.addOption([]const u8, "crti_dir", crti_path);

    const exe = b.addExecutable(.{
        .name = "jit",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "jit", .module = jit },
                .{ .name = "build_options", .module = options.createModule() },
            },
        }),
    });
    b.installArtifact(exe);

    const mod_tests = b.addTest(.{
        .root_module = jit,
    });

    const run_mod_tests = b.addRunArtifact(mod_tests);

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_mod_tests.step);
}
