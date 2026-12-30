package dev.luma.verba.updates;

import java.io.ByteArrayInputStream;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.List;
import okhttp3.*;

public final class TraceChecks {
    public static void main(String[] args)throws Exception {
        Request request=new Request.Builder()
                .url("https://release-assets.githubusercontent.com/private-file?sig=SECRET")
                .header("Authorization","SECRET").build();
        Response r=new Response.Builder().request(request).message("SECRET")
                .protocol(Protocol.HTTP_2).code(206).header("Location","SECRET").build();
        List<String> events=new ArrayList<>();
        if (UpdateTrace.sink!=null) throw new AssertionError("must be opt in");
        UpdateTrace.sink=events::add;
        UpdateTrace trace=new UpdateTrace(2,1);
        trace.requestHeadersEnd(null, request);
        trace.responseHeadersEnd(null, r);
        try (InputStream in=trace.body(new ByteArrayInputStream(new byte[]{1,2,3}))) {
            if(in.read(new byte[5])!=3)throw new AssertionError("corrupt payload");
        }
        trace.responseBodyEnd(null,3);
        UpdateTrace.sink=null;
        String text=events.toString();
        if(text.contains("SECRET") || text.contains("private-file") || text.contains("https:")
            || !text.contains("206") || !text.contains("firstByteMs=") || !text.contains("bytes=3"))
            throw new AssertionError("missing or unsafe diagnostics");
        System.out.println("Opt-in diagnostics preserve body and never print URLs or headers.");
    }
}
