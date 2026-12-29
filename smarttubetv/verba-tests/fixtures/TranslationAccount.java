package dev.luma.youtubetv;

/** JVM only. Swapping the selected account does not require a YouTube session. */
final class TranslationAccount {
    static TranslationSettings.Identity selected = TranslationSettings.Identity.guest(true);
    static TranslationSettings.Identity current() { return selected; }
}
