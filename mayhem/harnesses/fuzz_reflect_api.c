// Fuzz the SPIRV-Reflect C query/mutation API after a successful parse.
// Input layout: 4 control bytes, then the SPIR-V module bytes.
//   byte 0: bit0 -> SPV_REFLECT_MODULE_FLAG_NO_COPY
//   byte 1: new binding number   byte 2: new set number   byte 3: new location
// Every Enumerate* / Get* call is made module-wide and per entry point, then the Change*
// calls rewrite the SPIR-V words (spvReflectGetCode) and everything is re-enumerated.
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "spirv_reflect.h"

#define ENUM(fn, T, ...)                                                   \
  do {                                                                     \
    uint32_t n = 0;                                                        \
    if (fn(__VA_ARGS__, &n, NULL) == SPV_REFLECT_RESULT_SUCCESS && n) {    \
      T* arr = (T*)calloc(n, sizeof(T));                                   \
      if (arr) {                                                           \
        fn(__VA_ARGS__, &n, arr);                                          \
        free(arr);                                                         \
      }                                                                    \
    }                                                                      \
  } while (0)

static volatile uint32_t sink;

static void query(SpvReflectShaderModule* m) {
  SpvReflectResult r;
  ENUM(spvReflectEnumerateDescriptorBindings, SpvReflectDescriptorBinding*, m);
  ENUM(spvReflectEnumerateDescriptorSets, SpvReflectDescriptorSet*, m);
  ENUM(spvReflectEnumerateInterfaceVariables, SpvReflectInterfaceVariable*, m);
  ENUM(spvReflectEnumerateInputVariables, SpvReflectInterfaceVariable*, m);
  ENUM(spvReflectEnumerateOutputVariables, SpvReflectInterfaceVariable*, m);
  ENUM(spvReflectEnumeratePushConstantBlocks, SpvReflectBlockVariable*, m);
  ENUM(spvReflectEnumerateSpecializationConstants, SpvReflectSpecializationConstant*, m);
  for (uint32_t i = 0; i < 4; ++i) {
    if (spvReflectGetDescriptorBinding(m, i, i, &r)) sink++;
    if (spvReflectGetDescriptorSet(m, i, &r)) sink++;
    if (spvReflectGetInputVariableByLocation(m, i, &r)) sink++;
    if (spvReflectGetOutputVariableByLocation(m, i, &r)) sink++;
    if (spvReflectGetPushConstantBlock(m, i, &r)) sink++;
  }
  if (spvReflectGetInputVariableBySemantic(m, "POSITION", &r)) sink++;
  if (spvReflectGetOutputVariableBySemantic(m, "SV_Target", &r)) sink++;
  for (uint32_t e = 0; e < m->entry_point_count; ++e) {
    const char* ep = m->entry_points[e].name;
    if (!ep) continue;
    if (spvReflectGetEntryPoint(m, ep)) sink++;
    ENUM(spvReflectEnumerateEntryPointDescriptorBindings, SpvReflectDescriptorBinding*, m, ep);
    ENUM(spvReflectEnumerateEntryPointDescriptorSets, SpvReflectDescriptorSet*, m, ep);
    ENUM(spvReflectEnumerateEntryPointInterfaceVariables, SpvReflectInterfaceVariable*, m, ep);
    ENUM(spvReflectEnumerateEntryPointInputVariables, SpvReflectInterfaceVariable*, m, ep);
    ENUM(spvReflectEnumerateEntryPointOutputVariables, SpvReflectInterfaceVariable*, m, ep);
    ENUM(spvReflectEnumerateEntryPointPushConstantBlocks, SpvReflectBlockVariable*, m, ep);
    for (uint32_t i = 0; i < 4; ++i) {
      if (spvReflectGetEntryPointDescriptorBinding(m, ep, i, i, &r)) sink++;
      if (spvReflectGetEntryPointDescriptorSet(m, ep, i, &r)) sink++;
      if (spvReflectGetEntryPointInputVariableByLocation(m, ep, i, &r)) sink++;
      if (spvReflectGetEntryPointOutputVariableByLocation(m, ep, i, &r)) sink++;
      if (spvReflectGetEntryPointPushConstantBlock(m, ep, &r)) sink++;
    }
    if (spvReflectGetEntryPointInputVariableBySemantic(m, ep, "POSITION", &r)) sink++;
    if (spvReflectGetEntryPointOutputVariableBySemantic(m, ep, "SV_Target", &r)) sink++;
  }
}

// The library rejects modules shorter than the 5-word SPIR-V header (CreateParser:
// SPIRV_MINIMUM_FILE_SIZE), but reads header word 2 before checking, so shorter modules are
// rejected here (see fuzz_reflect.cpp; the spirv_reflect_cli target keeps that bug reachable).
#define SPIRV_HEADER_BYTES (5 * 4)

int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  if (size < 4 + SPIRV_HEADER_BYTES) return -1;
  const uint8_t flags = data[0], new_binding = data[1], new_set = data[2], new_loc = data[3];
  size -= 4;
  // A private, 4-byte-aligned, mutable copy: with NO_COPY the module keeps this pointer
  // and the Change* calls write into it.
  uint32_t* code = (uint32_t*)malloc(size ? size : 1);
  if (!code) return 0;
  memcpy(code, data + 4, size);

  SpvReflectShaderModule m;
  SpvReflectModuleFlags mf = (flags & 1) ? SPV_REFLECT_MODULE_FLAG_NO_COPY : SPV_REFLECT_MODULE_FLAG_NONE;
  if (spvReflectCreateShaderModule2(mf, size, code, &m) != SPV_REFLECT_RESULT_SUCCESS) {
    free(code);
    return 0;
  }
  query(&m);

  SpvReflectResult r;
  uint32_t n = 0;
  if (spvReflectEnumerateDescriptorBindings(&m, &n, NULL) == SPV_REFLECT_RESULT_SUCCESS && n) {
    SpvReflectDescriptorBinding** b = (SpvReflectDescriptorBinding**)calloc(n, sizeof(*b));
    if (b && spvReflectEnumerateDescriptorBindings(&m, &n, b) == SPV_REFLECT_RESULT_SUCCESS)
      spvReflectChangeDescriptorBindingNumbers(&m, b[0], new_binding,
                                               (flags & 2) ? SPV_REFLECT_SET_NUMBER_DONT_CHANGE : new_set);
    free(b);
  }
  n = 0;
  if (spvReflectEnumerateDescriptorSets(&m, &n, NULL) == SPV_REFLECT_RESULT_SUCCESS && n) {
    SpvReflectDescriptorSet** s = (SpvReflectDescriptorSet**)calloc(n, sizeof(*s));
    if (s && spvReflectEnumerateDescriptorSets(&m, &n, s) == SPV_REFLECT_RESULT_SUCCESS)
      spvReflectChangeDescriptorSetNumber(&m, s[n - 1], new_set ^ 1u);
    free(s);
  }
  const SpvReflectInterfaceVariable* in = spvReflectGetInputVariableByLocation(&m, 0, &r);
  if (in) spvReflectChangeInputVariableLocation(&m, in, new_loc);
  const SpvReflectInterfaceVariable* out = spvReflectGetOutputVariableByLocation(&m, 0, &r);
  if (out) spvReflectChangeOutputVariableLocation(&m, out, new_loc);

  query(&m);
  const uint32_t* p = spvReflectGetCode(&m);
  uint32_t words = spvReflectGetCodeSize(&m) / 4;
  if (p && words) sink += p[words - 1];

  spvReflectDestroyShaderModule(&m);
  free(code);
  return 0;
}
