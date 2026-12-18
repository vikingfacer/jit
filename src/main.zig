const std = @import("std");
const jit = @import("jit");
const build_options = @import("build_options");

const max_open_parens = 256;

const BfCompiler = struct {
    cxt: *jit.Context,
    void_type: jit.Type,
    int_type: jit.Type,
    byte_type: jit.Type,
    array_type: jit.Type,
    func_getchar: jit.Function,
    func_putchar: jit.Function,
    func: jit.Function,
    cur_block: jit.Block,
    int_zero: jit.RValue,
    int_one: jit.RValue,
    byte_zero: jit.RValue,
    byte_one: jit.RValue,
    data_cells: jit.LValue,
    idx: jit.LValue,
    num_open_parens: usize = 0,
    paren_test: [max_open_parens]jit.Block = undefined,
    paren_body: [max_open_parens]jit.Block = undefined,
    paren_after: [max_open_parens]jit.Block = undefined,
    line: c_int = 1,
    column: c_int = 1,
    filename: [:0]const u8,

    fn get_current_data(self: *BfCompiler, loc: jit.Location) !jit.LValue {
        var data_cells = self.data_cells;
        var idx = self.idx;
        return self.cxt.new_array_access(loc, try data_cells.as_rvalue(), try idx.as_rvalue());
    }

    fn current_data_is_zero(self: *BfCompiler, loc: jit.Location) !jit.RValue {
        var cur = try self.get_current_data(loc);
        return self.cxt.new_comparison(loc, .Eq, try cur.as_rvalue(), self.byte_zero);
    }

    fn compile_char(self: *BfCompiler, ch: u8) !void {
        const loc = self.cxt.new_location(self.filename, self.line, self.column);
        switch (ch) {
            '>' => {
                self.cur_block.add_comment(loc, "'>': idx += 1;");
                self.cur_block.add_assignment_op(loc, self.idx, .Plus, self.int_one);
            },
            '<' => {
                self.cur_block.add_comment(loc, "'<': idx -= 1;");
                self.cur_block.add_assignment_op(loc, self.idx, .Minus, self.int_one);
            },
            '+' => {
                self.cur_block.add_comment(loc, "'+': data[idx] += 1;");
                const cur = try self.get_current_data(loc);
                self.cur_block.add_assignment_op(loc, cur, .Plus, self.byte_one);
            },
            '-' => {
                self.cur_block.add_comment(loc, "'-': data[idx] -= 1;");
                const cur = try self.get_current_data(loc);
                self.cur_block.add_assignment_op(loc, cur, .Minus, self.byte_one);
            },
            '.' => {
                var cur = try self.get_current_data(loc);
                const arg_val = try self.cxt.new_cast(loc, try cur.as_rvalue(), self.int_type);
                var args = [_]jit.RValue{arg_val};
                const call = try self.cxt.new_call(loc, self.func_putchar, &args);
                self.cur_block.add_comment(loc, "'.': putchar((int)data[idx]);");
                self.cur_block.add_evaluation(loc, call);
            },
            ',' => {
                var args = [_]jit.RValue{};
                const call = try self.cxt.new_call(loc, self.func_getchar, &args);
                self.cur_block.add_comment(loc, "',': data[idx] = (unsigned char)getchar();");
                const cur = try self.get_current_data(loc);
                self.cur_block.add_assignment(loc, cur, try self.cxt.new_cast(loc, call, self.byte_type));
            },
            '[' => {
                var loop_test = try self.func.new_block("loop_test");
                const on_zero = try self.func.new_block("on_zero");
                const on_non_zero = try self.func.new_block("on_non_zero");

                if (self.num_open_parens == max_open_parens) return error.TooManyOpenParens;

                self.cur_block.end_with_jump(loc, loop_test);
                loop_test.add_comment(loc, "'['");
                loop_test.end_with_conditional(loc, try self.current_data_is_zero(loc), on_zero, on_non_zero);

                self.paren_test[self.num_open_parens] = loop_test;
                self.paren_body[self.num_open_parens] = on_non_zero;
                self.paren_after[self.num_open_parens] = on_zero;
                self.num_open_parens += 1;
                self.cur_block = on_non_zero;
            },
            ']' => {
                self.cur_block.add_comment(loc, "']'");
                if (self.num_open_parens == 0) return error.MismatchedParens;
                self.num_open_parens -= 1;
                self.cur_block.end_with_jump(loc, self.paren_test[self.num_open_parens]);
                self.cur_block = self.paren_after[self.num_open_parens];
            },
            '\n' => {
                self.line += 1;
                self.column = 0;
            },
            else => {},
        }

        if (ch != '\n') self.column += 1;
    }
};

fn make_main(cxt: *jit.Context, int_type: jit.Type) !jit.Function {
    const param_argc = try cxt.new_parameter(jit.Location.empty(), int_type, "argc");
    var char_type = try cxt.get_type(.Char);
    var char_ptr_type = try char_type.get_pointer();
    const char_ptr_ptr_type = try char_ptr_type.get_pointer();
    const param_argv = try cxt.new_parameter(jit.Location.empty(), char_ptr_ptr_type, "argv");
    var params = [_]jit.Parameter{ param_argc, param_argv };
    return cxt.new_function(jit.Location.empty(), .Exported, int_type, "main", &params, false);
}

fn compile_bf(allocator: std.mem.Allocator, filename: [:0]const u8, source: []const u8) !jit.Context {
    var cxt = try jit.Context.init(.{
        .program_name = "bfc",
        .optimization_level = 3,
        .debug_info = true,
        .driver_options = &.{
            "-B" ++ build_options.crti_dir ++ "/",
            "-L" ++ build_options.crti_dir,
        },
    });

    const void_type = try cxt.get_type(.Void);
    const int_type = try cxt.get_type(.Int);
    const byte_type = try cxt.get_type(.UnsignedChar);
    const array_type = try cxt.new_array_type(jit.Location.empty(), byte_type, 30000);

    var getchar_params = [_]jit.Parameter{};
    const func_getchar = try cxt.new_function(jit.Location.empty(), .Imported, int_type, "getchar", &getchar_params, false);

    const param_c = try cxt.new_parameter(jit.Location.empty(), int_type, "c");
    var putchar_params = [_]jit.Parameter{param_c};
    const func_putchar = try cxt.new_function(jit.Location.empty(), .Imported, int_type, "putchar", &putchar_params, false);

    var func = try make_main(&cxt, int_type);
    const cur_block = try func.new_block("initial");

    var bfc = BfCompiler{
        .cxt = &cxt,
        .void_type = void_type,
        .int_type = int_type,
        .byte_type = byte_type,
        .array_type = array_type,
        .func_getchar = func_getchar,
        .func_putchar = func_putchar,
        .func = func,
        .cur_block = cur_block,
        .int_zero = try cxt.zero(int_type),
        .int_one = try cxt.one(int_type),
        .byte_zero = try cxt.zero(byte_type),
        .byte_one = try cxt.one(byte_type),
        .data_cells = try cxt.new_global(jit.Location.empty(), .Internal, array_type, "data_cells"),
        .idx = try func.new_local(jit.Location.empty(), int_type, "idx"),
        .filename = filename,
    };
    _ = allocator;

    bfc.cur_block.add_comment(jit.Location.empty(), "idx = 0;");
    bfc.cur_block.add_assignment(jit.Location.empty(), bfc.idx, bfc.int_zero);

    for (source) |ch| {
        try bfc.compile_char(ch);
    }

    if (bfc.num_open_parens != 0) return error.MismatchedParens;
    bfc.cur_block.end_with_return(jit.Location.empty(), bfc.int_zero);

    return cxt;
}

pub fn main(init: std.process.Init) !void {
    const arena: std.mem.Allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);

    if (args.len != 3) {
        std.log.err("usage: {s} INPUT.bf OUTPUT", .{if (args.len > 0) args[0] else "bfc"});
        std.process.exit(1);
    }

    const input_path: [:0]const u8 = args[1];
    const output_path: [:0]const u8 = args[2];

    const source = std.Io.Dir.cwd().readFileAlloc(init.io, input_path, arena, .limited(16 * 1024 * 1024)) catch |err| {
        std.log.err("unable to read {s}: {s}", .{ input_path, @errorName(err) });
        std.process.exit(1);
    };

    var cxt = compile_bf(arena, input_path, source) catch |err| {
        std.log.err("compile failed: {s}", .{@errorName(err)});
        std.process.exit(1);
    };
    defer cxt.deinit();

    cxt.compile_to_file(.Executable, output_path);
    if (cxt.get_first_error()) |e| {
        std.log.err("libgccjit: {s}", .{e});
        std.process.exit(1);
    }
}
