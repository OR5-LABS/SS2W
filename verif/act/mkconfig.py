#!/usr/bin/env python3
"""mkconfig.py <riscv-arch-test checkout> <out dir> <gcc prefix> <sail_riscv_sim> [0|1 interrupts, default 1]

Describes SS2W to the RISC-V Architectural Certification Tests. It starts from the
checkout's own Hazard3 description (same memory map and test devices as verif/tb/vtop.cpp)
and changes what differs, so this file is the list of our architectural choices.
"""
import json, os, re, sys, yaml
act, out, gcc, sail = sys.argv[1:5]
irq = len(sys.argv) < 6 or sys.argv[5] == "1"     # 0: the core built with IRQ_EN=0
src = f"{act}/config/cores/hazard3/hazard3-rv32imacb-u-pmp"
name = "ss2w" if irq else "ss2w-noirq"
os.makedirs(out, exist_ok=True)

# ---- UDB description ---------------------------------------------------------------
d = yaml.safe_load(open(f"{src}/hazard3-rv32imacb-u-pmp.yaml"))
d["name"] = name
d["description"] = "SS2W: dual-issue RV32IMAC, machine mode only, " + ("timer, software and external interrupt" if irq else "no interrupt inputs (IRQ_EN=0)")
# RV32IMAC_Zicsr_Zifencei_Zicntr
keep = {"I", "M", "Zmmul", "A", "Zaamo", "Zalrsc", "C", "Zca", "Zicsr", "Zifencei", "Zicntr", "Sm"}
ext = [e for e in d["implemented_extensions"] if e["name"] in keep]
d["implemented_extensions"] = ext
p = d["params"]
for k in p:
    if k.startswith("REPORT_"): p[k] = True          # mtval is written for these traps
hpm = [3 <= i <= 6 for i in range(32)]
p.update({
    "MTVAL_WIDTH": 32,
    "REPORT_VA_IN_MTVAL_ON_BREAKPOINT": True,
    "TRAP_ON_UNIMPLEMENTED_CSR": True,
    "MISALIGNED_LDST": True, "MISALIGNED_LDST_EXCEPTION_PRIORITY": "low",
    "MISALIGNED_MAX_ATOMICITY_GRANULE_SIZE": 0, "MISALIGNED_SPLIT_STRATEGY": "custom",
    "MARCHID_IMPLEMENTED": True, "ARCH_ID_VALUE": 0x41535452,
    "MIMPID_IMPLEMENTED": False, "WFI_FINITE": True,
    "HPM_COUNTER_EN": hpm, "HPM_EVENTS": [0, 1, 2, 3, 4, 5, 6],
    "MCOUNTINHIBIT_IMPLEMENTED": True, "COUNTINHIBIT_EN": [False] * 32,   # reads as zero
    "MEI_INTR_IMPL": irq, "MSI_INTR_IMPL": irq, "MTI_INTR_IMPL": irq,
    "NUM_PMP_ENTRIES": 0,
})
for i in range(3, 7): p[f"HPM_COUNTER{i}_WIDTH"] = 64
p["MCOUNTENABLE_EN"] = [False] * 32
p["MTVEC_MODES"] = [0]                               # direct trap vectors only: mtvec.MODE reads 0
for k in ("IMP_ID_VALUE", "MTVEC_BASE_ALIGNMENT_VECTORED", "MUTABLE_MISA_B", "MUTABLE_MISA_U", "U_MODE_ENDIANNESS",
          "UXLEN", "TRAP_ON_ECALL_FROM_U", "NUM_USABLE_PMP_ENTRIES", "PMP_GRANULARITY", "PMP_NA4_SUPPORTED",
          "PMP_NAPOT_SUPPORTED", "PMP_TOR_SUPPORTED"):
    p.pop(k, None)
with open(f"{out}/{name}.yaml", "w") as f: yaml.safe_dump(d, f, sort_keys=False)

# ---- Sail reference model ----------------------------------------------------------
j = json.loads(re.sub(r"^\s*//.*$", "", open(f"{src}/sail.json").read(), flags=re.M))
b = j["base"]
b["mcountinhibit"]["writable_bits"]["value"] = "0x0000_0000"
b["writable_hpm_counters"]["value"] = "0x0000_0078"
b["mcounteren_writable_bits"]["value"] = "0x0"
for k in ("illegal_instruction", "software_breakpoint", "load_access_fault", "samo_access_fault", "fetch_access_fault",
          "load_address_misaligned", "samo_address_misaligned", "fetch_address_misaligned"):
    b["xtval_nonzero"][k] = True
b["mtvec"]["vectored"]["supported"] = False
m = j["memory"]
m["pmp"].update({"count": 0, "usable_count": 0})
m["misaligned"]["exceptions"]["load_store"] = {"None": None}
m["regions"][1]["attributes"]["misaligned_exceptions"]["load_store"] = {"None": None}
j["platform"].update({"archid": 0x41535452, "impid": 0, "wfi_is_nop": True})
for k in j["platform"]["interrupts"]["machine"].values(): k["supported"] = irq
j["platform"]["reservation"].update({"reservation_set_size_exp": 2, "require_exact_reservation_addr": True,
                                     "invalidate_on_same_hart_store": True, "invalidate_on_xret": False})
e = j["extensions"]
for k in ("B", "U", "Zcb", "Zba", "Zbb", "Zbs", "Zbc", "Zbkb", "Zbkc", "Zbkx", "Zicond", "Zihintntl", "Zihintpause"):
    e[k]["supported"] = False
json.dump(j, open(f"{out}/sail.json", "w"), indent=1)

# ---- macros, linker script, framework file ---------------------------------------
s = open(f"{src}/rvmodel_macros.h").read()
s = re.sub(r"#define RVMODEL_BOOT .*?\n\n", "", s, flags=re.S)                     # nothing to boot
s = re.sub(r"#define RVMODEL_ACCESS_FAULT_ADDRESS_\w+ .*\n", "", s)                 # no bus errors
open(f"{out}/rvmodel_macros.h", "w").write(s)
open(f"{out}/link.ld", "w").write(open(f"{src}/link.ld").read())
open(f"{out}/test_config.yaml", "w").write(f"""name: {name}
compiler_exe: {gcc}gcc
objdump_exe: {gcc}objdump
ref_model_exe: {sail}
udb_config: {name}.yaml
linker_script: link.ld
dut_include_dir: .
""")
print(out, name)
