// UVM DPI for Verilator: the vendor-neutral parts of uvm-core's uvm_dpi.cc
// (report/common, regex, command-line). HDL backdoor + polling are compiled
// off on the SV side via +define+UVM_HDL_NO_DPI (this project uses no backdoor).
#include <stdlib.h>
#ifdef __cplusplus
extern "C" {
#endif
#include "uvm_dpi.h"
#include "uvm_common.c"
#include "uvm_regex.cc"
#include "uvm_svcmd_dpi.c"
#ifdef __cplusplus
}
#endif
