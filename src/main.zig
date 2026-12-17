const std = @import("std");
const Io = std.Io;

const jit = @import("jit");

fn create_code(cxt: *jit.Context) !void {
    const void_type: jit.Type =
        try cxt.get_type(jit.Types.Void);
    const char_ptr_type: jit.Type =
        try cxt.get_type(jit.Types.ConstCharPtr);
    var param_name: jit.Parameter = try cxt.new_parameter(jit.Location.empty(), char_ptr_type, "name");
    var parameters = [_]jit.Parameter{param_name};
    var func: jit.Function = try cxt.new_function(jit.Location.empty(), jit.FunctionKind.Exported, void_type, "Greet", &parameters, false);

    const param_format: jit.Parameter = try cxt.new_parameter(jit.Location.empty(), char_ptr_type, "format");
    var params_format = [_]jit.Parameter{param_format};
    const printf_func: jit.Function = try cxt.new_function(jit.Location.empty(), jit.FunctionKind.Imported, try cxt.get_type(jit.Types.Int), "printf", &params_format, true);
    var args = [_]jit.RValue{ try cxt.new_string_literal("hello %s\n"), try param_name.as_rvalue() };

    var block = try func.new_block("");
    block.add_evaluation(jit.Location.empty(), try cxt.new_call(jit.Location.empty(), printf_func, &args));

    block.end_with_void_return(jit.Location.empty());
}

pub fn main(init: std.process.Init) !void {

    // This is appropriate for anything that lives as long as the process.
    const arena: std.mem.Allocator = init.arena.allocator();

    // Accessing command line arguments:
    const args = try init.minimal.args.toSlice(arena);
    for (args) |arg| {
        std.log.info("arg: {s}", .{arg});
    }

    // In order to do I/O operations need an `Io` instance.
    const io = init.io;

    // Stdout is for the actual output of your application, for example if you
    // are implementing gzip, then only the compressed bytes should be sent to
    // stdout, not any debugging messages.
    var stdout_buffer: [1024]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const stdout_writer = &stdout_file_writer.interface;

    try stdout_writer.flush(); // Don't forget to flush!

    var context =
        jit.Context.init(.{
            .program_name = "printf",
            .dump_generated_code = true,
        }) catch |err| {
            return err;
        };
    try create_code(&context);
    var result = try context.compile();
    defer result.deinit();

    const ptr = try result.get_code("Greet");
    const Greet = *const fn ([*:0]const u8) callconv(.c) void;
    const greet: Greet = @ptrCast(ptr);

    greet("world");
}
