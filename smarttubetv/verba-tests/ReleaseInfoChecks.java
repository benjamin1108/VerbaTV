package dev.luma.verba.updates;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.net.URL;
import java.nio.charset.StandardCharsets;

public final class ReleaseInfoChecks {
    private static void require(boolean pass) { if (!pass) throw new AssertionError(); }
    private static void checkBytes(ReleaseInfo r, String value, boolean expected) throws Exception {
        try {
            r.copy(new ByteArrayInputStream(value.getBytes(StandardCharsets.UTF_8)), new ByteArrayOutputStream(), n -> {});
            require(expected);
        } catch (IOException e) { require(!expected); }
    }

    public static void main(String[] args) throws Exception {
        String item = "{'bytes':3,'sha256':'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'}";
        String metadata = "{'packageName':'dev.luma.verba.smarttv','versionCode':2502,'versionName':'0.3.2',"
                + "'artifacts':{'arm64-v8a':" + item + ",'universal':" + item + "}}";
        ReleaseInfo r = ReleaseInfo.parse(metadata, true);
        require(r.asset.equals("Verba-TV-arm64-v8a.apk") && r.code == 2502);
        require(ReleaseInfo.parse(metadata, false).asset.equals("Verba-TV-universal.apk"));
        for (String bad : new String[]{metadata.replace("0.3.2", "1/../../"), metadata.replace("verba", "other"),
                metadata.replace("bytes':3", "bytes':-1")}) {
            try { ReleaseInfo.parse(bad, true); throw new AssertionError(); } catch (IOException ok) { }
        }
        require(ReleaseInfo.trusted(new URL(ReleaseInfo.ROOT + "latest/download/update.json")));
        require(ReleaseInfo.trusted(new URL("https://release-assets.githubusercontent.com/asset")));
        require(!ReleaseInfo.trusted(new URL("http://github.com/benjamin1108/VerbaTV/releases/file")));
        require(!ReleaseInfo.trusted(new URL("https://github.com/other/app/releases/file")));
        require(!ReleaseInfo.trusted(new URL("https://github.com.example.com/asset")));
        checkBytes(r, "abc", true);
        checkBytes(r, "abd", false);
        checkBytes(r, "ab", false);
        checkBytes(r, "abcd", false);
        System.out.println("Release metadata, allowed origins, ABI choice and download integrity passed.");
    }
}
