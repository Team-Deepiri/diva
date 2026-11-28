# Zero-copy sensor frame pipeline foundation (issue #133)

This is a foundation, not the complete Phase 4 sensor pipeline. It proves a
deterministic frame-descriptor handoff through a bounded ring buffer and an
in-place filter chain in pure Diva. Jetson capture, DMA, GPU placement, and the
30fps target remain deferred.

## What is implemented

- `stdlib/std/sensor.diva`:
  - `Frame` is a four-word descriptor allocated with `mem_alloc`:
    `[data_ptr, len, timestamp_ns, seq]`. A frame is passed between stages as
    an integer handle to that descriptor. `frame_new`, `frame_data_ptr`,
    `frame_len`, `frame_timestamp_ns`, `frame_seq`, `frame_sample`,
    `frame_set_sample`, `frame_free`, and `frame_release` make up the API.
  - `ring_new(capacity)`, `ring_push`, `ring_pop`, `ring_len`,
    `ring_capacity`, and `ring_free` implement a bounded FIFO of frame handles.
    Push/pop only moves a handle into or out of a ring slot; it never copies
    sample bytes. `ring_pop` transfers frame ownership to the caller, and a
    full ring returns `1` as a back-pressure signal.
  - `sensor_sim_next` generates deterministic five-sample frames
    (`[10, 20, 90, 20, 10]` plus a per-frame baseline) with 33,333,333ns
    intervals starting at 1,000,000,000ns. `sensor_sim_reset` restarts seq at 0.
  - `filter_median3` removes the centre spike in place over clamped 3-sample
    windows. `filter_ema(frame, alpha)` applies an integer EMA with `alpha`
    scaled to 0..100. `filter_chain` applies median3 then EMA(50) to the same
    sample buffer.
- `tests/sensor.sh`: FIFO order, ring wraparound, timestamps/sequence numbers,
  pointer identity across handoff, filter output, and a 10,000-frame
  throughput-style loop.

Struct parameters and return values are not implemented in this compiler yet,
so the descriptor is represented by a handle instead of a `struct Frame` value.
This is an ABI detail, not a copy: accessors read the same four words, and the
sample buffer address is unchanged from producer to consumer.

## Build and run

```sh
DI_STDLIB_DIR=$PWD/stdlib DIVA_NO_EXTERNAL=1 \
DI_RUNTIME_O=$PWD/bootstrap/runtime-linux-amd64.o \
./bootstrap/diva-linux-amd64 build "$PWD/compiler" /tmp/opencode/drv-sensor

DIVA_PURE_DRIVER=/tmp/opencode/drv-sensor bash tests/sensor.sh
```

`tests/sensor.sh` builds its own driver from the bootstrap seed when
`DIVA_PURE_DRIVER` is not set.

## Explicitly deferred

- V4L2 camera capture and zero-copy DMA buffer import (`mmap`/DMABUF).
- GPU tensor placement, `tensor::to_device`, and resize/normalize on device.
- Inference runtime integration and detection output over network or GPIO.
- Compiler-checked buffer ownership and static use-after-free prevention.
- Multi-stage back-pressure with blocking channels; the ring only reports full.
- Zero runtime heap allocations in the hot path: this foundation still uses
  `mem_alloc` for frame descriptors and simulated sample buffers.
- The 30fps end-to-end Jetson/MobileNet acceptance target and allocator-hook
  verification from issue #133. Timestamps model 30fps cadence but do not
  measure or guarantee real-time performance.

None of these gaps are satisfied by this change; it is only the testable
CPU-side buffer/ring/filter foundation.
