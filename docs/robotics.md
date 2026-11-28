# Robotics control foundation (Issue #132)

`stdlib/std/robotics.diva` and `stdlib/std/robot_hw.diva` add a **host-side,
deterministic** robotics control-loop library. Everything is written in Diva;
there are no C/C++ sources. This is a simulation/testable foundation, **not**
an ARM64 real-time runtime.

## Controller state

`struct Controller` declares the six-word state record:

| Field | Meaning |
|-------|---------|
| `target` | desired measured value |
| `measured` | most recent sensor sample |
| `output` | most recent actuator command |
| `integral` | clamped error accumulator |
| `previous_error` | error from the prior tick |
| `dt` | tick interval (defaults to 1 when non-positive) |

The compiler does not yet lower struct returns, struct-by-value mutation across
calls, or field writes through references. The public API therefore carries the
state as an **opaque handle** (`int`) to a six-word block with exactly this
layout. A future `&mut Controller` lowering can replace the handle without
changing the control math.

## Discrete PID

`controller_init(target, dt)` allocates and initialises the state; returns `0`
on allocation failure. `controller_update(c, measured)` computes:

```
error     = target - measured
integral  = clamp(integral + error * dt, -16, 16)
derivative = (error - previous_error) / dt
output    = (8 * error + 1 * integral + 1 * derivative) / 16
```

Gains are integer fixed point with denominator 16 (`KP=8`, `KI=1`, `KD=1`).
The integral clamp prevents windup for a plant that integrates output. Integer
division truncates toward zero. `controller_reset(c)` clears `measured`,
`output`, `integral`, and `previous_error` while preserving `target` and `dt`.
Accessors (`controller_target`, `controller_measured`, `controller_output`,
`controller_integral`, `controller_previous_error`, `controller_dt`,
`controller_error`) and `controller_free(c)` are provided for tests.

## Sensor/actuator FFI and simulation

The minimal host contract is:

```di
extern func robot_sensor_read(id: int): int
extern func robot_actuator_write(id: int, value: int): int
```

The literal declarations live in `stdlib/std/robot_ffi.diva`. That module is
**contract-only** and is not imported by simulation builds: the self-hosted
pure-ELF path (`DIVA_NO_EXTERNAL=1`) rejects externs with no linked backend.
`stdlib/std/robot_hw.diva` exposes the same contract as data
(`robot_ffi_read_name`, `robot_ffi_write_name`, `robot_ffi_read_signature`,
`robot_ffi_write_signature`, `robot_ffi_contract_count`, plus a
`RobotFfiDecl` record) so it can be inspected and tested without linking a
device backend.

The simulation backend is implemented in Diva on top of `std/mem.diva`: a
16-channel integer table (`robot_hw_sim_init`, `robot_hw_sim_read`,
`robot_hw_sim_write`, `robot_hw_sim_reset`, `robot_hw_sim_free`). Invalid
channel IDs read as `0` and writes return `-1`.

`robotics.diva` exposes `sensor_read(id)` and `actuator_write(id, value)`, which
currently route to this deterministic simulation table. A real hardware build
would bind these wrappers to the `extern` contract; that binding is deferred.

## Example and tests

`examples/robot_loop.diva` runs eight fixed iterations: it reads the simulated
plant, updates the controller, writes the command through `actuator_write`, and
prints the plant value and absolute error. `tests/robotics.sh` builds the
self-hosted driver, runs the PID convergence, reset, actuator-write, and
FFI-contract cases in `tests/cases/robotics/`, parses the contract-only module,
and checks the example's plant/error trace.

```sh
DI_STDLIB_DIR="$PWD/stdlib" DIVA_NO_EXTERNAL=1 \
DI_RUNTIME_O="$PWD/bootstrap/runtime-linux-amd64.o" \
./bootstrap/diva-linux-amd64 build "$PWD/compiler" /tmp/opencode/drv-robotics

sh tests/robotics.sh
DIVA_TEST_FAST=1 timeout 1500 bash tests/run.sh
```

## Explicitly deferred

- **ARM64 hardware execution**, including real-time/deadline scheduling and
  timing analysis on target boards.
- **DMA** sensor/actuator transfers and any device-tree/mmap register access.
- **Hardware FFI binding**: implementing `robot_sensor_read` /
  `robot_actuator_write` in a target backend, plus channel naming, scaling,
  calibration, and fault handling beyond the integer table.
- Struct-by-reference controller state once compiler lowering supports it.
