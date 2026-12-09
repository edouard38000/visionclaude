# Glossary

**Channel mode**: VisionClaude talks to a Claude Code session running on the Mac, on the user's Claude subscription. The mode Edouard films with.

**Gateway mode**: VisionClaude talks to Claude through its own server with an API key, billed per token.

**Frame**: one still picture taken from the glasses' camera and sent to Claude.

**Utterance**: one thing the wearer says, from the moment they start speaking to the pause that ends it; Claude answers each utterance once.

**Reply voice**: the spoken voice Claude's answer is read in, played through the glasses.

**Look**: Claude asking for a fresh Frame because it needs to see; no Frame is sent unless Claude looks.

**Voiceprint**: a short recording of the owner's voice, taken once, that later Utterances are compared with.

**Owner-only listening**: the setting under which an Utterance that does not match the Voiceprint is ignored and never reaches Claude.

**Glasses**: a camera wearable (or the phone's own camera) behind the one interface the app talks to: camera, mic, speaker, capabilities and state.

**Glasses adapter**: one brand's implementation of the Glasses interface (iPhone camera, Meta, simulated glasses, and later Mentra Live and Halo).

**Capabilities**: what a pair of Glasses declares it can do: live video or one photo per Look, a mic of its own or the iOS audio route, a speaker of its own, the iOS route, or none.
