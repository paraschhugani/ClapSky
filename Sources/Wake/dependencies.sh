sherpa=https://github.com/k2-fsa/sherpa-onnx/releases/download
source=https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/v1.12.39
ort=https://raw.githubusercontent.com/microsoft/onnxruntime/v1.24.4
fetch lib.tar.bz2 c3c1fbdd3fd5d5e705e8c16be03e1da38901753ce4a989a9ceb1f6c6eceedb7d \
 "$sherpa/v1.12.39/sherpa-onnx-v1.12.39-osx-arm64-static-no-tts-lib.tar.bz2"
fetch model.tar.bz2 f170013b4716e41b62b9bfd809687c207cef798ef9bc6534d524e17af9b6561a \
 "$sherpa/kws-models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01.tar.bz2"
fetch c-api.h 437b1279047877167d8fadc74a60d47f3df514d703fdac1c1b6851da9bc2fdb4 "$source/sherpa-onnx/c-api/c-api.h"
fetch k2-fsa.license cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30 "$source/LICENSE"
fetch microsoft.license 2f07c72751aed99790b8a4869cf2311df85a860b22ded05fa22803587a48922c "$ort/LICENSE"
fetch ThirdPartyNotices.txt 0e07b95f3a8d6230037707c5c4a2b554d12c4cb67369669ac255635528ffcee2 "$ort/ThirdPartyNotices.txt"
