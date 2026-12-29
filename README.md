# gen-mapping-zig

Write a flat version 3 source map as you emit JavaScript. Add a mapping
at the start of each span, pass a null original to end a mapped span,
then take an encoded JSON snapshot. The builder keeps equal columns in
insertion order, even when later calls fill in positions on earlier lines.

The only library dependency is
[sourcemap-codec-zig](https://github.com/smithersai/sourcemap-codec-zig).
Its revision and package hash are pinned in [build.zig.zon](build.zig.zon).
Node.js is only used to compare results with the JavaScript reference.

## Run the example

Start in a fresh directory with Git, Zig 0.17.1 and network access on
Linux x86-64. Keep the same shell throughout. The first build downloads
the codec and may take several minutes.

```sh
git clone https://github.com/smithersai/gen-mapping-zig.git
cd gen-mapping-zig
zig build example
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
```

Both test modes should pass. [The example](examples/demo.zig) writes one
line to standard error.

```json
{"version":3,"file":"out.js","names":["x"],"sources":["a.ts"],"sourcesContent":["x()"],"mappings":"AAAAA","ignoreList":[]}
```

## Generate a map from your own program

Create a new sibling project from the library checkout.

```sh
cd ..
mkdir map_consumer
cd map_consumer
zig init
```

In the consumer's `build.zig.zon`, add this entry inside `.dependencies`.

```zig
.gen_mapping = .{ .path = "../gen-mapping-zig" },
```

In `build.zig`, insert these lines immediately after the declaration of `exe`.

```zig
const dep = b.dependency("gen_mapping", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("gen_mapping", dep.module("gen_mapping"));
```

Replace `src/main.zig` with the following program.

```zig
const std = @import("std");
const api = @import("gen_mapping");

pub fn main(init: std.process.Init) !void {
    var map = try api.GenMapping.init(init.gpa, .{});
    defer map.deinit();
    const generated = api.Position{ .line = 1, .column = 0 };
    try map.addMapping(generated, .{ .source = "a.ts", .line = 1, .column = 0 });
    const data = try map.toEncodedMap(init.gpa);
    defer init.gpa.free(data);
    std.debug.print("{s}\n", .{data});
}
```

Run `zig build run`. Expect one line on standard error.

```json
{"version":3,"names":[],"sources":["a.ts"],"sourcesContent":[null],"mappings":"AAAA","ignoreList":[]}
```

On the `const generated` line only, change the column from 0 to 5.
Run again. Only the mappings string changes, from `AAAA` to `KAAA`.
Restore the column to 0 and run once more to confirm the original output.
If Zig cannot resolve the import, check the sibling directory name and
the spelling of `gen_mapping` in both build files.

Remove just this scratch consumer and return to the library.

```sh
cd ..
rm -rf map_consumer
cd gen-mapping-zig
```

## Choose the right coordinates

| Method | Generated and original lines | Behavior |
| --- | --- | --- |
| `addMapping` | Start at 1 | Preserve every segment. |
| `addSegment` | Start at 0 | Preserve every segment. |
| `maybeAddMapping` | Start at 1 | Skip a redundant position. |
| `maybeAddSegment` | Start at 0 | Skip a redundant position. |

Columns always start at 0 and count UTF-16 code units. A character such as
🍀 occupies two columns. The caller computes positions. A null original
or an empty source starts an unmapped span. The two `maybe` methods look
at the segment immediately to the left of the insertion point on the same
line. They skip an identical original source, line, column and name. They
also skip unmapped spans at the start of a line or after an unmapped span.
For predictable compression, add positions in generated order.

## Manage sources and memory

- Use the options `.file` and `.source_root` to set the output file name
  and source root. Empty file names, roots and symbol names are omitted.
- A mapping's `.content` applies only when the source is first registered.
  Use `setSourceContent(source, text)` to replace it. Pass `null` to clear
  it or `""` to embed an empty file.
- `setIgnore(source, flag)` registers the source even when the flag is
  false. Removing and re-adding an ignored source moves its index to the
  end of the ignore list. Source and name indices follow first use.
- The builder copies retained UTF-8 strings. Treat its fields as private
  and call `deinit()` once. A failed edit leaves the previous map intact.
  Each `toEncodedMap(allocator)` result outlives the builder and belongs
  to the caller. Free it with that allocator.

## Limits

The default `.max_lines` is 1,000,000 generated lines. A distant mapping
allocates all intervening rows. Set a smaller limit for untrusted input.
Zero-based line numbers, columns and indices must fit in 0 through
2,147,483,647. Invalid coordinates, allocation failures and invalid UTF-8
in retained strings return errors. This release emits flat encoded maps.
It does not flatten sections, read maps or compose compiler transforms.

## Compare with npm

From the library directory, use Node.js 24.22.2 and npm.

```sh
npm ci --prefix tests --omit=optional --ignore-scripts --no-audit --no-fund
zig build parity
```

Expect `Matched 201 encoded maps byte for byte after 17599 operations`.
The [reference suite](tests/parity.mjs) compares serialized output with
[@jridgewell/gen-mapping 0.3.13](https://www.npmjs.com/package/@jridgewell/gen-mapping/v/0.3.13).
To remove dependencies and build outputs in this fresh clone, run

```sh
rm -rf tests/node_modules .zig-cache zig-out zig-pkg
git status --short
```

The final status should be empty.

## License

[MIT](LICENSE), including Justin Ridgewell's original notice.
