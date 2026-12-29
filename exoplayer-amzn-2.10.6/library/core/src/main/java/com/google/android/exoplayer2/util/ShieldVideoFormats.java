package com.google.android.exoplayer2.util;

/** Filter the unsupported ten-bit VP9 track before both automatic and restored selection. */
public final class ShieldVideoFormats {
  private ShieldVideoFormats() {}

  public static boolean reject(String device, String mime, String codecs, String id) {
    if (!"mdarcy".equalsIgnoreCase(device) && !"darcy".equalsIgnoreCase(device)
        && !"foster".equalsIgnoreCase(device) && !"sif".equalsIgnoreCase(device)) return false;
    if (codecs != null && (codecs.equals("vp9.2") || codecs.startsWith("vp9.2.")
        || codecs.startsWith("vp09.02.") || codecs.equals("vp09.02"))) return true;
    // A manifest may advertise only the VP9 MIME and itag, with no profile string.
    return "video/x-vnd.on2.vp9".equals(mime) && id != null && id.length() == 3
        && id.startsWith("33") && id.charAt(2) >= '0' && id.charAt(2) <= '7';
  }
}
