/// Embedded version metadata read from `VERSION` at compile time.
module add_ui.versioninfo;

import std.string : strip;

enum string APP_NAME = "audio-device-duplicator";
enum string APP_DISPLAY_NAME = "Audio Device Duplicator";
enum string APP_TAGLINE = "Virtual Audio Cable, Auto Format/Mixdown Bridge & Self-Healing APO";
enum string APP_VERSION = strip(import("VERSION"));
enum string APP_REPO_URL = "https://github.com/Desktop-Tooling/audio-device-duplicator";

string appVersionLine() @safe pure nothrow
{
    return APP_NAME ~ " " ~ APP_VERSION;
}

unittest
{
    assert(APP_VERSION.length > 0);
    assert(appVersionLine() == "audio-device-duplicator " ~ APP_VERSION);
}
