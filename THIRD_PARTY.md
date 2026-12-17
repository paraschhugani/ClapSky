# Third-party software and models

The optional speech build downloads [Phonon 40M Multilingual](https://huggingface.co/gradium/phonon-40m-multilingual) by Gradium, including its q8 weights, configuration, tokenizer and default voice, for local speech. These files are used unmodified under [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/) for noncommercial use. The [ptts 0.9.0](https://github.com/gradium-ai/xn-ptts/releases/tag/v0.9.0) runtime is available under MIT or Apache-2.0. See LICENSE-MIT and LICENSE-APACHE in the app bundle.

The keyword detector, silence gate and dependency checks adapt [Skywake](https://github.com/wjayesh/skywake/tree/7c73c6356ee9fb042cd1dddcca5022860e01c47f). The original MIT notice and dependency details are in [Skywake-LICENSE.txt](Sources/Wake/Skywake-LICENSE.txt) and [Skywake-THIRD-PARTY.md](Sources/Wake/Skywake-THIRD-PARTY.md) and in the app bundle.

[Skyvoice](https://github.com/wjayesh/skyvoice) informed the approach to reading the Skydive overlay. ChatGPT and Skydive are separate products from OpenAI.
