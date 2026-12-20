import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.*;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.*;
import javax.xml.parsers.DocumentBuilderFactory;
import org.w3c.dom.*;

/** Device-local GameWatch resource adapter. No network, package management, mounts or service calls. */
public final class GwConfig {
    static final int TARGET = 10086;
    static final String NAME = "com_vivo_gw_namelist.xml";
    static final String KEY = "key_interpolated_fps_list";
    static final int MAX = 16 * 1024 * 1024;
    static final Pattern COMMENT = Pattern.compile("\\s*\\{\\s*\"version\"\\s*:\\s*([0-9]{1,9})\\s*\\}\\s*");

    static void require(boolean pass, String msg) throws IOException {
        if (!pass) throw new IOException(msg);
    }

    static byte[] read(ZipFile zip, ZipEntry entry, int limit) throws IOException {
        require(entry != null && entry.getSize() >= 0 && entry.getSize() <= limit, "invalid entry size");
        byte[] bytes = new byte[(int)entry.getSize()];
        try (DataInputStream in = new DataInputStream(zip.getInputStream(entry))) {
            in.readFully(bytes);
            require(in.read() == -1, "trailing entry data");
        }
        CRC32 crc = new CRC32(); crc.update(bytes);
        require(crc.getValue() == entry.getCrc(), "bad entry CRC");
        return bytes;
    }

    // The same reversible byte layout as the existing patch_gamewatch_config.py format reader.
    static byte[] transform(byte[] src, boolean toXml) {
        byte[] dst = new byte[src.length];
        for (int i = 0; i < src.length; ++i) {
            int n = toXml ? i & 7 : (-i) & 7;
            int b = (~src[i]) & 255;
            dst[i] = (byte)((b << n) | (b >>> (8 - n)));
        }
        return dst;
    }

    static int version(ZipFile z) throws IOException {
        Matcher m = COMMENT.matcher(String.valueOf(z.getComment()));
        require(m.matches(), "unsupported config version metadata");
        return Integer.parseInt(m.group(1));
    }

    static String route(String xml, String model) throws Exception {
        require(!xml.contains("<!DOCTYPE") && !xml.contains("<!ENTITY"), "invalid XML declaration");
        DocumentBuilderFactory factory = DocumentBuilderFactory.newInstance();
        factory.setExpandEntityReferences(false);
        Document doc = factory.newDocumentBuilder().parse(new ByteArrayInputStream(xml.getBytes(StandardCharsets.UTF_8)));
        NodeList lists = doc.getElementsByTagName("list"); int found = 0;
        String route = ""; boolean nova = false;
        for (int i = 0; i < lists.getLength(); i++) {
            Element list = (Element)lists.item(i);
            if (!KEY.equals(list.getAttribute("name"))) continue;
            require("localSettings".equals(list.getParentNode().getNodeName()), "unknown list scope");
            found++;
            NodeList items = list.getElementsByTagName("item");
            for (int j = 0; j < items.getLength(); j++) {
                Element e = (Element)items.item(j);
                String feature = e.getAttribute("name"), models = e.getAttribute("model");
                require(!models.isEmpty() && !feature.isEmpty() && !models.contains("*"), "ambiguous route");
                if (feature.equals("nova")) nova = true;
                for (String token : models.split("-")) if (token.trim().equals(model)) {
                    if (route.isEmpty() || feature.equals("nova")) route = feature;
                }
            }
        }
        require(found == 1 && nova, "unknown interpolation schema");
        return route;
    }

    static byte[] add(byte[] source, String model) throws Exception {
        String xml = new String(source, StandardCharsets.UTF_8);
        require(Arrays.equals(source, xml.getBytes(StandardCharsets.UTF_8)), "not UTF-8");
        String head = "<list name=\"" + KEY + "\">";
        int pos = xml.indexOf(head), end = xml.indexOf("</list>", pos);
        require(pos >= 0 && pos == xml.lastIndexOf(head) && end > pos, "unsupported list format");
        String line = xml.contains("\r\n") ? "\r\n" : "\n";
        String patch = "    <item name=\"nova\" model=\"" + model + "\" value=\"0\"/>" + line + "        ";
        String out = xml.substring(0,end) + patch + xml.substring(end);
        require(route(out, model).equals("nova"), "mapping readback failed");
        return out.getBytes(StandardCharsets.UTF_8);
    }

    static void write(ZipFile src, File dest, byte[] replacement) throws Exception {
        require(dest.createNewFile(), "output already exists");
        try (ZipOutputStream out = new ZipOutputStream(new BufferedOutputStream(new FileOutputStream(dest)))) {
            out.setComment("{\"version\":" + TARGET + "}");
            Set<String> names = new HashSet<>(); long total = 0;
            Enumeration<? extends ZipEntry> entries = src.entries();
            while (entries.hasMoreElements()) {
                ZipEntry e = entries.nextElement(); String n = e.getName();
                require(names.add(n) && n.matches("[a-zA-Z0-9_.-]{1,180}") && !n.contains(".."), "invalid entry name");
                require(e.getMethod() == ZipEntry.DEFLATED && (total += e.getSize()) <= 64L*1024*1024, "unsupported ZIP layout");
                ZipEntry copy = new ZipEntry(n);
                copy.setTime(e.getTime()); copy.setExtra(e.getExtra()); copy.setComment(e.getComment());
                out.putNextEntry(copy);
                out.write(n.equals(NAME) ? replacement : read(src,e,MAX)); out.closeEntry();
            }
        }
        try (ZipFile check = new ZipFile(dest)) {
            require(version(check)==TARGET && check.size()==src.size(), "invalid output ZIP");
            Enumeration<? extends ZipEntry> entries = src.entries();
            while (entries.hasMoreElements()) {
                ZipEntry e = entries.nextElement(), saved = check.getEntry(e.getName());
                require(saved!=null && Arrays.equals(e.getExtra(),saved.getExtra()), "resource metadata changed");
                if (NAME.equals(e.getName())) require(Arrays.equals(read(check,saved,MAX),replacement), "mapping mismatch");
                else require(e.getSize()==saved.getSize() && e.getCrc()==saved.getCrc(), "other resource changed");
            }
        }
    }

    static void run(String[] args) throws Exception {
        require(args.length==7, "expected model, mode, APK, local, shared, provider, output");
        String model=args[0], mode=args[1];
        require(model.equals("PD2266") || model.equals("PD2337") || model.equals("PD2545"), "unknown model");
        require(mode.equals("auto") || mode.equals("pin") || mode.equals("inspect"), "unknown mode");
        File dest = new File(args[6]);
        File asset = File.createTempFile("gw-", ".zip", dest.getParentFile());
        try {
            try (ZipFile apk = new ZipFile(args[2])) {
                Enumeration<? extends ZipEntry> all=apk.entries(); ZipEntry candidate=null;
                while (all.hasMoreElements()) {
                    ZipEntry e=all.nextElement();
                    if (!e.getName().matches("assets/vge_configs_[0-9]+\\.zip")) continue;
                    require(candidate==null, "multiple APK configs"); candidate=e;
                }
                require(candidate!=null, "missing APK config");
                Files.write(asset.toPath(),read(apk,candidate,MAX));
                try (ZipFile base=new ZipFile(asset)) {
                    require(candidate.getName().equals("assets/vge_configs_"+version(base)+".zip"),"asset version mismatch");
                }
            }
            File best=null; int high=-1;
            for (File f : new File[]{asset,new File(args[3]),new File(args[4]),new File(args[5])}) {
                if (!f.exists()) continue;
                require(f.isFile() && !Files.isSymbolicLink(f.toPath()) && f.length()<=MAX,"unsafe source");
                try (ZipFile zip = new ZipFile(f)) {
                    int v=version(zip);
                    if (v==high) require(Arrays.equals(Files.readAllBytes(best.toPath()),Files.readAllBytes(f.toPath())),"ambiguous equal versions");
                    if (v>high) { best=f; high=v; }
                }
            }
            require(best!=null && high>0, "no usable config");
            try (ZipFile src=new ZipFile(best)) {
                require(src.size()>0 && src.size()<=128,"unexpected config count");
                byte[] raw=read(src,src.getEntry(NAME),2*1024*1024), xml=transform(raw,true);
                String existing=route(new String(xml,StandardCharsets.UTF_8),model);
                if (!existing.isEmpty() && !mode.equals("pin")) { System.out.println("native:"+high); return; }
                require(high<TARGET,"source version >= 10086, cannot take precedence");
                if (mode.equals("inspect")) { System.out.println("missing:"+high); return; }
                write(src,dest,existing.isEmpty()?transform(add(xml,model),false):raw);
                System.out.println("generated:"+high);
            }
        } finally { Files.deleteIfExists(asset.toPath()); }
    }
    public static void main(String[] args) {
        try { run(args); } catch (Exception e) { System.err.println("GW: "+e.getMessage()); System.exit(1); }
    }
}
