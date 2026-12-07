# open-iov-smolvm-vfio

Linux x86_64 **VFIO-mdev PCIe GPU passthrough** patches for [`libkrun`](https://github.com/containers/libkrun) and [`smolvm`](https://github.com/smol-machines/smolvm), live-verified end-to-end against [`open-iov-3090-rs`](https://github.com/luke/open-iov-3090-rs) (`vgpu_rs.ko`) on an NVIDIA GeForce RTX 3090 (`GA102`).

Keeping these patches in a separate companion repo keeps `open-iov-3090-rs` 100% focused on the host GPU mediator and its Verus/Kani proofs — `vgpu_rs.ko` exposes standard Linux VFIO-mdev devices (`/sys/bus/mdev/devices/<uuid>`) and requires zero VMM-specific changes.

---

## Architecture

- **`patches/libkrun-vfio-mdev.patch`** (against `libkrun` `83f7f594b15ba920a187f72ab6a5b39e5e363bb0`):
  - Adds `krun_add_vfio_mdev(ctx_id, sysfs_path)` FFI API (`include/libkrun.h`, `src/libkrun/src/lib.rs`, `src/vmm/src/{resources,builder,device_manager/kvm/mmio}.rs`).
  - Adds `src/devices/src/vfio_pci.rs`:
    - Opens `/dev/vfio/vfio` + `/dev/vfio/<iommu_group>`, sets `VFIO_TYPE1v2_IOMMU`, and maps guest RAM via `VFIO_IOMMU_MAP_DMA`.
    - Emulates PCI Configuration Mechanism #1 (`0xCF8`/`0xCFC`) with a minimal 3-device topology:
      - `00:00.0` Intel 440FX Host Bridge (`8086:1237`)
      - `00:01.0` PCIe Root Port (`8086:3420`, Gen4 x16, disjoint non-pref `0xD200_0000..0xDFFF_FFFF` & 64-bit pref `0xE000_0000..0xF1FF_FFFF` windows)
      - `01:00.0` VFIO-mdev GPU Endpoint (`BAR0 @ 0xD200_0000` 16 MiB, `BAR1 @ 0xE000_0000` 256 MiB 64-bit pref at `0x14/0x18`, `BAR3 @ 0xF000_0000` 32 MiB 64-bit pref at `0x1c/0x20`).
    - Supports MSI-X (table + PBA interception on BAR0), MSI, and INTx fallback via `KVM_SIGNAL_MSI` + background `eventfd` poller thread.
- **`patches/smolvm-vfio-mdev.patch`** (against `smolvm` `836793a206ead08d69a540f3113ebf5e2ef53f39`):
  - Adds repeatable `--vfio-mdev <PATH>` flag to `smolvm direct-boot` (`src/cli/direct_boot.rs`).
  - Resolves `krun_add_vfio_mdev` dynamically in `KrunFunctions` (`src/agent/krun.rs`) and makes `libkrunfw` preload optional when running `direct-boot` with an external `--kernel`.

---

## Quick Start

```bash
# 1. Apply patches to your local libkrun and smolvm checkouts
./scripts/apply-patches.sh /path/to/libkrun /path/to/smolvm

# 2. Build libkrun.so (Linux x86_64; requires libclang-dev)
cd /path/to/libkrun && make -j$(nproc) BLK=1 NET=1

# 3. Build smolvm
cd /path/to/smolvm && cargo build --release --bin smolvm

# 4. Create an open-iov-3090-rs mdev slice on the host
UUID=$(cat /proc/sys/kernel/random/uuid)
echo "$UUID" > /sys/bus/pci/devices/0000:c6:00.0/mdev_supported_types/pci-2g/create

# 5. Boot an Ubuntu 24.04 microVM with the RTX 3090 vGPU attached
ulimit -l unlimited
smolvm direct-boot \
  --lib-dir /path/to/libkrun/target/release \
  --kernel vmlinuz-6.8 --kernel-format image-zstd \
  --initrd initrd-6.8 --disable-implicit-init \
  --disk ubuntu-24.04.raw:rw \
  --cmdline "root=/dev/vda1 rw console=hvc0 nokaslr pci=conf1" \
  --cpus 4 --mem 4096 \
  --vfio-mdev "/sys/bus/mdev/devices/$UUID"
```

---

## Live Hardware Verification (`kpg-epyc-01`, RTX 3090 `GA102`, `pci-2g` Slice)

Booted Ubuntu 24.04 (`6.8.0-106-generic`) with stock consumer NVIDIA `570.144` Open RM driver inside `smolvm` + patched `libkrun.so` in **5.3 seconds** to `nvidia-smi`:

```text
+-----------------------------------------------------------------------------------------+
| NVIDIA-SMI 570.144                Driver Version: 570.144        CUDA Version: 12.8     |
|-----------------------------------------+------------------------+----------------------+
|   0  NVIDIA GeForce RTX 3090        Off |   00000000:01:00.0 Off |                  N/A |
|  0%   32C    P8             39W /  420W |       0MiB /   2048MiB |      0%      Default |
+-----------------------------------------+------------------------+----------------------+
--- CUDA cuInit + sm_86 FP32 SGEMM + 128 MiB Bit-Exact DMA ---
SMOLVM_CUDA_PASS: dev=NVIDIA GeForce RTX 3090 mem=1999MiB dma128M=38.3ms mismatches=0
--- Vulkan ---
GPU0:
	apiVersion         = 1.4.303
	deviceName         = NVIDIA GeForce RTX 3090
	driverInfo         = 570.144
=== SMOLVM_VGPU_TEST_COMPLETE ===
```

- **128 MiB HtoD + DtoH CUDA DMA (256 MiB round-trip):** `38.3 ms` (**6.68 GiB/s**), **0 mismatches**.
- **Vulkan:** `1.4.303` (`NVIDIA GeForce RTX 3090`, driver `570.144`).
- **Host Isolation & Teardown:** `0` GPU MMU faults, Verus physical VRAM scrub `2048 MiB` in `2,121 ms`, clean GSP teardown (`WPR2_HI=0x00000000`).
- **Unit Tests:** `cargo test -p krun-devices vfio_pci` — **4 / 4 PASS**.
