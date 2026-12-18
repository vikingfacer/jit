# zig-jit

A Zig project using [libgccjit](https://gcc.gnu.org/onlinedocs/jit/) to compile Brainfuck programs into native executables.

## Build

```sh
zig build
```

## Usage

```sh
./zig-out/bin/jit INPUT.bf OUTPUT
```

Example:

```sh
./zig-out/bin/jit examples/alphabet.bf alphabet
./alphabet
```
