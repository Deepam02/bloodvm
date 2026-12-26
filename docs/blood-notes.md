# Notes on Blood 0.0.23

What we learned that the guides don't say plainly.

- Inside `match` and `is`, payloads can't be mutated. Prefer flat state over enums that carry mutable structs.
- A dedicated thread can't reach a layer that has parameters or state on another thread's frame. Pass plain values to the thread and `provide` the layers in a helper function it calls (`cpu_thread`).
- A layer's `let` steps must be single calls to plain functions, with a written type.
- A closure's failure can't be caught when its row is open. Have it return a `Result`.
- `catch { e => ... }` over several error types may only ignore or rethrow. Name each type.
- A `@c_fn` is left out of an executable unless something takes its address, even if an `extern service` calls it. See `link_helpers` in `host/ram.blood`.
- Slices cross FFI as (pointer, length). Write `@ptr` to pass only the pointer.
- Attributes for JSON are `@std.Json(rename: "x")` and `@std.Json(deny_unknown_fields)`; fields with a default or an `Option` type are optional.
- The compiler cache can't live inside the checkout. Set `BLOOD_CACHE_DIR`.
