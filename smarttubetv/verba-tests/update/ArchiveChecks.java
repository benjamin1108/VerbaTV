package dev.luma.verba.updates;

import java.io.IOException;

public final class ArchiveChecks {
    private static void reject(ReleaseInfo release,String name,String version,long installed,long code,String[] old,String[] current) throws Exception {
        try { release.verifyIdentity(name,version,installed,code,old,current); throw new AssertionError("accepted bad archive"); }
        catch(UpdateError expected) { }
    }

    public static void main(String[] args) throws Exception {
        ReleaseInfo r=ReleaseInfo.parse(ManifestChecks.raw,new String[]{"armeabi-v7a"});
        String app=ReleaseInfo.PACKAGE,v=r.version;
        String[] cert={"current signer"};
        r.verifyIdentity(app,v,2508,2509,cert,cert.clone());
        reject(r,"other",v,2508,2509,cert,cert);
        reject(r,app,"0.3.9",2508,2509,cert,cert);
        reject(r,app,v,2508,2510,cert,cert);
        reject(r,app,v,2509,2509,cert,cert);
        reject(r,app,v,2510,2509,cert,cert);
        reject(r,app,v,2508,2509,cert,new String[]{"untrusted"});
        reject(r,app,v,2508,2509,null,cert);
        reject(r,app,v,2508,2509,cert,null);
        reject(r,app,v,2508,2509,cert,new String[]{cert[0], "extra"});
        reject(r,app,v,2508,2509,new String[0],new String[0]);
        System.out.println("Package name, installed code, target version and single signer checks passed.");
    }
}
