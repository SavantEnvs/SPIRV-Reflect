// Fuzz the SPIR-V reflection parser through the public C++ wrapper, then walk every
// reflected structure with upstream's own text and YAML dumpers (common/output_stream.cpp),
// exactly what the `spirv-reflect` CLI does with a .spv file.
#include <cstddef>
#include <cstdint>
#include <sstream>

#include "spirv_reflect.h"
#include "common/output_stream.h"

// Library contract: a SPIR-V module starts with a 5-word header, and spvReflectCreateShaderModule
// rejects anything shorter (CreateParser: size < SPIRV_MINIMUM_FILE_SIZE ->
// SPV_REFLECT_RESULT_ERROR_SPIRV_INVALID_CODE_SIZE). Shorter buffers are rejected here because
// CreateShaderModule reads header word 2 (the generator) BEFORE that check, so every buffer under
// 12 bytes -- including libFuzzer's mandatory empty first input -- is a heap-buffer-overflow that
// would stop libFuzzer before it fuzzes anything. That bug stays reachable through the
// spirv_reflect_cli (AFL, file input) target, which runs each input in its own process.
static const size_t kSpirvHeaderBytes = 5 * 4;

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  if (size < kSpirvHeaderBytes) return -1;
  spv_reflect::ShaderModule module(size, data);
  if (module.GetResult() != SPV_REFLECT_RESULT_SUCCESS) return 0;
  std::ostringstream os;
  WriteReflection(module, false, os);
  WriteReflection(module, true, os);
  SpvReflectToYaml yaml(module.GetShaderModule(), 2);
  os << yaml;
  return 0;
}
