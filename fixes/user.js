// Firefox cannot use its content/audio sandboxes under PRoot because Android
// does not provide the kernel features they need. Without these settings tabs
// crash and video/audio playback fails.
user_pref("security.sandbox.content.level", 0);
user_pref("media.cubeb.sandbox", false);
user_pref("media.allow-audio-non-utility", true);
user_pref("media.rdd-process.enabled", false);
