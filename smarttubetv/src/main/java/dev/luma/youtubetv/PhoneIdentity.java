package dev.luma.youtubetv;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import java.io.IOException;
import java.net.*;
import java.security.*;
import java.security.cert.X509Certificate;
import java.util.Date;
import java.util.Locale;
import javax.net.ssl.*;
import javax.security.auth.x500.X500Principal;

/** The TLS identity never leaves this TV. It is independent of provider credentials. */
final class PhoneIdentity extends X509ExtendedKeyManager {
    private static final String ALIAS = "verba.phone.local.ec.v1";
    private final PrivateKey key;
    private final X509Certificate certificate;
    final SSLContext context;
    final String fingerprint;

    static InetAddress address(Context context) throws IOException {
        ConnectivityManager net = (ConnectivityManager) context.getSystemService(Context.CONNECTIVITY_SERVICE);
        Network network = net.getActiveNetwork();
        NetworkCapabilities caps = network == null ? null : net.getNetworkCapabilities(network);
        LinkProperties link = network == null ? null : net.getLinkProperties(network);
        if (caps != null && link != null && (caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
                || caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI))) {
            for (LinkAddress a : link.getLinkAddresses()) {
                InetAddress ip = a.getAddress();
                if (ip instanceof Inet4Address && ip.isSiteLocalAddress()) return ip;
            }
        }
        throw new IOException("LAN unavailable");
    }

    PhoneIdentity() throws GeneralSecurityException, IOException {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        X509Certificate old = (X509Certificate) store.getCertificate(ALIAS);
        long now = System.currentTimeMillis();
        if (old == null || old.getNotAfter().getTime() < now + 86400000L || old.getNotBefore().getTime() > now) {
            KeyPairGenerator generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore");
            generator.initialize(new KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN | KeyProperties.PURPOSE_VERIFY)
                    .setAlgorithmParameterSpec(new java.security.spec.ECGenParameterSpec("secp256r1"))
                    // Conscrypt delegates a pre-hashed TLS transcript to AndroidKeyStore.
                    .setDigests(KeyProperties.DIGEST_NONE, KeyProperties.DIGEST_SHA256, KeyProperties.DIGEST_SHA384, KeyProperties.DIGEST_SHA512)
                    .setCertificateSubject(new X500Principal("CN=Verba TV Local Setup"))
                    .setCertificateNotBefore(new Date(now - 86400000L))
                    .setCertificateNotAfter(new Date(now + 364L * 86400000L)).build());
            generator.generateKeyPair();
        }
        key = (PrivateKey) store.getKey(ALIAS, null);
        certificate = (X509Certificate) store.getCertificate(ALIAS);
        certificate.verify(certificate.getPublicKey());
        fingerprint = PairingSession.hex(MessageDigest.getInstance("SHA-256").digest(certificate.getEncoded())).toUpperCase(Locale.ROOT);
        context = SSLContext.getInstance("TLS");
        context.init(new KeyManager[]{this}, null, null);
    }

    @Override public String chooseServerAlias(String type, Principal[] issuers, Socket socket) {
        return "EC".equals(type) ? ALIAS : null;
    }
    @Override public String chooseEngineServerAlias(String type, Principal[] issuers, SSLEngine engine) {
        return chooseServerAlias(type, issuers, null);
    }
    @Override public String[] getServerAliases(String type, Principal[] issuers) {
        return "EC".equals(type) ? new String[]{ALIAS} : null;
    }
    @Override public X509Certificate[] getCertificateChain(String alias) {
        return ALIAS.equals(alias) ? new X509Certificate[]{certificate} : null;
    }
    @Override public PrivateKey getPrivateKey(String alias) { return ALIAS.equals(alias) ? key : null; }
    @Override public String[] getClientAliases(String type, Principal[] issuers) { return null; }
    @Override public String chooseClientAlias(String[] types, Principal[] issuers, Socket socket) { return null; }
}
