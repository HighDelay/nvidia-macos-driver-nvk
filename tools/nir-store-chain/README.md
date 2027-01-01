# NIR compute store-chain experiment

Opt in for a separate build with `NVK_EXTRA_PATCHES=nvk-nir-store-chain`
using [the existing NVK build](../../build/build_nvk.sh) and its 3.1 chain.
Keep the baseline and trial in separate output directories. Default builds
do not include this patch.

A generated compute kernel can initialize thousands of different array
elements in a row. Both variable copy propagation and dead write elimination
scan a growing list of facts. At 256 entries the experiment retains the last
128. Dropping a fact can lose an optimization, so also measure small shaders,
code size and execution time before enabling this by default. The IR stores
themselves must remain unless another transformation proves them dead.

When a constant is no longer forwarded, a saved value can remain a reference
to its source in another storage mode. A subsequent write to the source has
to invalidate such entries even if their destination belongs to a different
bucket. The cross-mode mask is conservative for the rest of the function.

## Running the CPU tests

On Intel macOS with Xcode and Python 3, point the runner at each trusted
Meson build directory containing compile_commands.json and the static NIR
libraries. It builds in a temporary directory and does not load a GPU driver.

```sh
python3 tools/nir-store-chain/run.py "$BASELINE/mesa/build"
python3 tools/nir-store-chain/run.py "$TRIAL/mesa/build"
```

* nir-diff saves element zero, overwrites it and checks the snapshot. A
  folded constant 27 or a load of the saved value is fine. Rereading the
  changed array is wrong.
* nir-relocate exercises copies through the same variable and branch clones.
* nir-bench checks overwrites, indirect aliasing, volatile accesses, barriers
  and a vertex case. It reports three trials per size. Only the two passes
  are timed. Shader construction and result validation are outside the timer.

These tests use generated IR. They do not measure an application's frame rate.
