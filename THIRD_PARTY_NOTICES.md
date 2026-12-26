# Third-party notices

The code in this repository is under the MIT License. It uses the following, which keep their own licences.

| What | Used for | Licence |
|---|---|---|
| [FluidAudio](https://github.com/FluidInference/FluidAudio) 0.18.8 | runs the voice; fetched by SwiftPM when you build | Apache 2.0, with its own `ThirdPartyLicenses` |
| [PocketTTS](https://huggingface.co/kyutai/pocket-tts) by Kyutai, converted to Core ML by FluidInference | the voice model; downloaded at first start, not in this repository | CC BY 4.0. Read the model card's conditions of use |

## The recordings
`Resources/Replies` and `Resources/Voice/alfred.wav` are computer-made. The voice began as a mixture of two stock voices of [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M) (Apache 2.0), was performed by [Chatterbox](https://github.com/resemble-ai/chatterbox) (MIT; its output carries an inaudible watermark), and the replies were spoken by PocketTTS (CC BY 4.0). No recording of a real person was given to these programs to copy, and no likeness to one is intended.

## Services and names
macOS, Safari and other product names belong to their owners and are used only to name what the app works with. Spoken questions are optional and use Claude Code, which you install and sign in to yourself under Anthropic's terms.
