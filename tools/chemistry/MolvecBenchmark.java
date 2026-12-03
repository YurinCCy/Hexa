import gov.nih.ncats.molvec.Molvec;
import java.awt.image.BufferedImage;
import java.io.BufferedReader;
import java.io.File;
import java.io.IOException;
import java.io.InputStreamReader;
import java.lang.management.ManagementFactory;
import java.nio.charset.StandardCharsets;
import java.util.Base64;
import javax.imageio.ImageIO;

class MolvecBenchmark {
    public static void main(String[] args) throws IOException {
        var input = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
        String line;
        while ((line = input.readLine()) != null) {
            String[] entry = line.split("\t");
            String molfile = "";
            long start = System.nanoTime();
            try {
                BufferedImage image = ImageIO.read(new File(entry[1]));
                if (image == null) throw new IOException("Unsupported image format");
                if (entry.length == 6) {
                    int left = (int) Math.floor(Double.parseDouble(entry[2]) * image.getWidth());
                    int top = (int) Math.floor(Double.parseDouble(entry[3]) * image.getHeight());
                    int right = (int) Math.ceil(Double.parseDouble(entry[4]) * image.getWidth());
                    int bottom = (int) Math.ceil(Double.parseDouble(entry[5]) * image.getHeight());
                    image = image.getSubimage(left, top, right - left, bottom - top);
                    // The recognizer expects a standalone raster instead of a
                    // view sharing the full worksheet's backing pixel buffer.
                    var crop = new BufferedImage(image.getWidth(), image.getHeight(), BufferedImage.TYPE_INT_RGB);
                    var graphics = crop.createGraphics();
                    try {
                        graphics.drawImage(image, 0, 0, null);
                    } finally {
                        graphics.dispose();
                    }
                    image = crop;
                }
                molfile = Molvec.ocr(image);
            } catch (IOException | RuntimeException error) {
                System.err.println(entry[0] + ": " + error.getClass().getSimpleName());
            }
            long timeMs = (System.nanoTime() - start) / 1_000_000;
            long heapBytes = ManagementFactory.getMemoryMXBean().getHeapMemoryUsage().getUsed();
            String encoded = Base64.getEncoder().encodeToString(molfile.getBytes(StandardCharsets.UTF_8));
            System.out.printf("HEXA\t%s\t%d\t%d\t%s%n", entry[0], timeMs, heapBytes, encoded);
        }
    }
}
