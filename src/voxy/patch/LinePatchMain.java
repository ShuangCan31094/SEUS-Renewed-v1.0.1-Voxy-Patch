package voxy.patch;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Base64;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.zip.CRC32;
import java.util.zip.Deflater;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * SEUS Renewed E2 + Voxy line patch applier.
 *
 * The jar contains no SEUS/E2 shader source files and no copy (plain or
 * obfuscated) of the target shaderpack. It only carries:
 *   - patch.txt : line-number edit instructions + base64 of inserted lines
 *   - order.txt : target zip entry order
 *   - meta.txt  : target zip entry metadata (timestamps / attributes / method)
 *   - add/*     : files created by the Voxy port itself
 * The user's local, unmodified "SEUS Renewed E2.zip" supplies every other byte.
 */
public final class LinePatchMain {

    private static final String ORIG = "SEUS-Renewed-v1.0.1.zip";
    private static final String OUT  = "SEUS-Renewed-v1.0.1\u00a7b[Voxy\u652f\u6301\u72481.3].zip";
    private static final String MD5  = "8faeb04d9953c9b10b0794acafc4c1aa";

    private LinePatchMain() {}

    public static void main(String[] args) {
        try {
            run();
        } catch (Exception e) {
            System.out.println("Patch failed: " + e);
            e.printStackTrace(System.out);
        }
    }

    private static void run() throws Exception {
        Path jarDir = jarDirectory();
        Path orig = locateOriginal(jarDir);
        if (orig == null) {
            System.out.println("Shaderpack not found! Place \"" + ORIG + "\" next to this jar.");
            return;
        }
        byte[] origBytes = Files.readAllBytes(orig);
        if (!MD5.equals(md5Hex(origBytes))) {
            System.out.println("MD5 check failed, not the original SEUS Renewed v1.0.1 zip!");
            return;
        }

        Map<String, FilePatch> patches = readPatches("patch.txt");
        List<OrderItem> order = readOrder();
        Map<String, Meta> metas = readMeta();

        ByteArrayOutputStream body = new ByteArrayOutputStream();
        List<Central> central = new ArrayList<>();

        try (ZipFile zf = new ZipFile(orig.toFile())) {
            for (OrderItem item : order) {
                Meta m = metas.get(item.name);
                if (m == null) throw new IOException("No metadata for " + item.name);

                byte[] data;
                if ("O".equals(item.kind)) {
                    ZipEntry e = zf.getEntry(item.name);
                    if (e == null) throw new IOException("Missing original entry " + item.name);
                    try (InputStream in = zf.getInputStream(e)) {
                        data = readAll(in);
                    }
                    FilePatch fp = patches.get(item.name);
                    if (fp != null) data = applyPatch(data, fp);
                } else if ("A".equals(item.kind)) {
                    data = resource("add/" + item.file);
                    if (data == null) throw new IOException("Missing added resource " + item.file);
                } else if ("C".equals(item.kind)) {
                    ZipEntry src = zf.getEntry(item.file);
                    if (src == null) throw new IOException("Missing copy-source entry " + item.file);
                    try (InputStream in = zf.getInputStream(src)) {
                        data = readAll(in);
                    }
                    FilePatch fp = patches.get(item.name);
                    if (fp != null) data = applyPatch(data, fp);
                } else {
                    data = new byte[0];
                }

                byte[] comp = deflate(data, m.method);
                CRC32 crc = new CRC32();
                crc.update(data, 0, data.length);
                int offset = body.size();
                byte[] nb = item.name.getBytes(StandardCharsets.UTF_8);

                u32(body, 0x04034b50);
                u16(body, m.extractVersion);
                u16(body, 0);              // flag
                u16(body, m.method);       // compression method
                u16(body, m.dosTime);
                u16(body, m.dosDate);
                u32(body, crc.getValue());
                u32(body, comp.length);    // compressed size
                u32(body, data.length);    // uncompressed size
                u16(body, nb.length);
                u16(body, 0);              // no local extra
                body.write(nb);
                body.write(comp);

                central.add(new Central(item.name, nb, m, crc.getValue(),
                                        comp.length, data.length, offset));
            }
        }

        int cdOffset = body.size();
        for (Central c : central) {
            u32(body, 0x02014b50);
            u16(body, c.meta.createVersion);
            u16(body, c.meta.extractVersion);
            u16(body, 0);
            u16(body, c.meta.method);
            u16(body, c.meta.dosTime);
            u16(body, c.meta.dosDate);
            u32(body, c.crc);
            u32(body, c.csize);
            u32(body, c.usize);
            u16(body, c.nameBytes.length);
            u16(body, c.meta.extra.length);
            u16(body, 0);
            u16(body, 0);
            u16(body, c.meta.internalAttr);
            u32(body, c.meta.externalAttr);
            u32(body, c.offset);
            body.write(c.nameBytes);
            body.write(c.meta.extra);
        }
        int cdSize = body.size() - cdOffset;

        u32(body, 0x06054b50);
        u16(body, 0);
        u16(body, 0);
        u16(body, central.size());
        u16(body, central.size());
        u32(body, cdSize);
        u32(body, cdOffset);
        u16(body, 0);

        Path out = jarDir.resolve(OUT);
        Path tmp = jarDir.resolve("." + OUT + ".tmp");
        Files.write(tmp, body.toByteArray());
        Files.move(tmp, out, StandardCopyOption.REPLACE_EXISTING);
        System.out.println("Export success.");
        System.out.println("Output: " + out);
    }

    private static byte[] deflate(byte[] data, int method) {
        if (method == 0) return data;
        Deflater d = new Deflater(6, true); // level 6, nowrap -> matches zlib(wbits=-15)
        d.setInput(data);
        d.finish();
        ByteArrayOutputStream bo = new ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        while (!d.finished()) {
            int n = d.deflate(buf);
            if (n > 0) bo.write(buf, 0, n);
        }
        d.end();
        return bo.toByteArray();
    }

    private static Path jarDirectory() throws Exception {
        try {
            File f = new File(LinePatchMain.class.getProtectionDomain()
                    .getCodeSource().getLocation().toURI());
            Path p = f.toPath();
            return Files.isDirectory(p) ? p : p.getParent();
        } catch (Exception e) {
            return Paths.get("").toAbsolutePath();
        }
    }

    private static Path locateOriginal(Path jarDir) {
        Path p = jarDir.resolve(ORIG);
        if (Files.isRegularFile(p)) return p;
        Path cwd = Paths.get("").toAbsolutePath().resolve(ORIG);
        if (Files.isRegularFile(cwd)) return cwd;
        return null;
    }

    private static byte[] resource(String name) throws IOException {
        try (InputStream in = LinePatchMain.class.getResourceAsStream("/" + name)) {
            return in == null ? null : readAll(in);
        }
    }

    private static byte[] readAll(InputStream in) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        int n;
        while ((n = in.read(buf)) >= 0) out.write(buf, 0, n);
        return out.toByteArray();
    }

    private static String resourceText(String name) throws IOException {
        byte[] b = resource(name);
        if (b == null) throw new IOException("Missing resource " + name);
        return new String(b, StandardCharsets.UTF_8);
    }

    private static List<String> textLines(String text) {
        String t = text.replace("\r\n", "\n");
        List<String> out = new ArrayList<>();
        int start = 0;
        while (true) {
            int p = t.indexOf('\n', start);
            if (p < 0) { out.add(t.substring(start)); return out; }
            out.add(t.substring(start, p));
            start = p + 1;
        }
    }

    private static Map<String, FilePatch> readPatches(String resource) throws IOException {
        Map<String, FilePatch> map = new LinkedHashMap<>();
        FilePatch cur = null;
        for (String line : textLines(resourceText(resource))) {
            if (line.startsWith("FILE\t")) {
                String[] f = line.split("\t", -1);
                cur = new FilePatch(f[1], f[2]);
                map.put(cur.name, cur);
            } else if (line.startsWith("EDIT\t")) {
                String[] f = line.split("\t", -1);
                String b64 = f[3];
                List<String> lines = new ArrayList<>();
                if (!"-".equals(b64)) {
                    String replacement = new String(Base64.getDecoder().decode(b64),
                                                    StandardCharsets.UTF_8);
                    lines.addAll(textLines(replacement));
                }
                cur.edits.add(new Edit(Integer.parseInt(f[1]), Integer.parseInt(f[2]), lines));
            }
        }
        return map;
    }

    private static byte[] applyPatch(byte[] original, FilePatch fp) throws IOException {
        String text = new String(original, StandardCharsets.UTF_8).replace("\r\n", "\n");
        List<String> src = textLines(text);
        List<String> out = new ArrayList<>(src.size() + 64);
        int pos = 0;
        for (Edit e : fp.edits) {
            if (e.i1 < pos || e.i1 > e.i2 || e.i2 > src.size())
                throw new IOException("Bad edit range in " + fp.name + ": " + e.i1 + "-" + e.i2);
            for (int i = pos; i < e.i1; i++) out.add(src.get(i));
            out.addAll(e.lines);
            pos = e.i2;
        }
        for (int i = pos; i < src.size(); i++) out.add(src.get(i));

        String sep = "crlf".equals(fp.newline) ? "\r\n" : "\n";
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < out.size(); i++) {
            if (i > 0) sb.append(sep);
            sb.append(out.get(i));
        }
        return sb.toString().getBytes(StandardCharsets.UTF_8);
    }

    private static List<OrderItem> readOrder() throws IOException {
        List<OrderItem> list = new ArrayList<>();
        for (String line : textLines(resourceText("order.txt"))) {
            if (line.isEmpty() || line.startsWith("#")) continue;
            String[] f = line.split("\t", -1);
            list.add(new OrderItem(f[0], f[1], f.length > 2 ? f[2] : null));
        }
        return list;
    }

    private static Map<String, Meta> readMeta() throws IOException {
        Map<String, Meta> map = new HashMap<>();
        for (String line : textLines(resourceText("meta.txt"))) {
            if (line.isEmpty() || line.startsWith("#")) continue;
            String[] f = line.split("\t", -1);
            // M, name, extractVer, dosTime, dosDate, createVer, intAttr, extAttr, extraHex, method
            int method = f.length > 9 ? Integer.parseInt(f[9]) : 0;
            map.put(f[1], new Meta(Integer.parseInt(f[2]), Integer.parseInt(f[3]),
                    Integer.parseInt(f[4]), Integer.parseInt(f[5]),
                    Long.parseLong(f[7]), Integer.parseInt(f[6]), hex(f[8]), method));
        }
        return map;
    }

    private static byte[] hex(String s) {
        byte[] out = new byte[s.length() / 2];
        for (int i = 0; i < out.length; i++)
            out[i] = (byte) Integer.parseInt(s.substring(i * 2, i * 2 + 2), 16);
        return out;
    }

    private static String md5Hex(byte[] b) throws Exception {
        byte[] d = MessageDigest.getInstance("MD5").digest(b);
        StringBuilder sb = new StringBuilder();
        for (byte x : d) sb.append(String.format("%02x", x & 0xff));
        return sb.toString();
    }

    private static void u16(ByteArrayOutputStream o, int v) {
        o.write(v & 0xff); o.write((v >>> 8) & 0xff);
    }

    private static void u32(ByteArrayOutputStream o, long v) {
        o.write((int) (v & 0xff)); o.write((int) ((v >>> 8) & 0xff));
        o.write((int) ((v >>> 16) & 0xff)); o.write((int) ((v >>> 24) & 0xff));
    }

    private static final class OrderItem {
        final String kind, name, file;
        OrderItem(String kind, String name, String file) {
            this.kind = kind; this.name = name; this.file = file;
        }
    }

    private static final class Meta {
        final int extractVersion, dosTime, dosDate, createVersion;
        final long externalAttr;
        final int internalAttr, method;
        final byte[] extra;
        Meta(int extractVersion, int dosTime, int dosDate, int createVersion,
             long externalAttr, int internalAttr, byte[] extra, int method) {
            this.extractVersion = extractVersion; this.dosTime = dosTime;
            this.dosDate = dosDate; this.createVersion = createVersion;
            this.externalAttr = externalAttr; this.internalAttr = internalAttr;
            this.extra = extra; this.method = method;
        }
    }

    private static final class Central {
        final String name;
        final byte[] nameBytes;
        final Meta meta;
        final long crc;
        final int csize, usize, offset;
        Central(String name, byte[] nameBytes, Meta meta, long crc,
                int csize, int usize, int offset) {
            this.name = name; this.nameBytes = nameBytes; this.meta = meta;
            this.crc = crc; this.csize = csize; this.usize = usize; this.offset = offset;
        }
    }

    private static final class Edit {
        final int i1, i2;
        final List<String> lines;
        Edit(int i1, int i2, List<String> lines) {
            this.i1 = i1; this.i2 = i2; this.lines = lines;
        }
    }

    private static final class FilePatch {
        final String name, newline;
        final List<Edit> edits = new ArrayList<>();
        FilePatch(String name, String newline) {
            this.name = name; this.newline = newline;
        }
    }
}
