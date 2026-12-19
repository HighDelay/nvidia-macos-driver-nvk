import java.awt.*;
import java.awt.image.BufferedImage;
import java.awt.image.VolatileImage;

public class JbrMaskProbe {
    public static void main(String[] args) {
        GraphicsConfiguration gc = GraphicsEnvironment.getLocalGraphicsEnvironment()
                .getDefaultScreenDevice().getDefaultConfiguration();
        if (!gc.getClass().getName().equals("sun.java2d.metal.MTLGraphicsConfig"))
            throw new IllegalStateException("Need Java2D Metal, got " + gc);
        VolatileImage target = gc.createCompatibleVolatileImage(324, 48, Transparency.OPAQUE);
        try {
            for (int attempt = 0; attempt < 3; attempt++) {
                if (target.validate(gc) == VolatileImage.IMAGE_INCOMPATIBLE ||
                        !target.getCapabilities().isAccelerated())
                    throw new IllegalStateException("Need an accelerated surface");
                Graphics2D g = target.createGraphics();
                try {
                    g.setColor(Color.BLACK);
                    g.fillRect(0, 0, 324, 48);
                    g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
                    g.setColor(Color.WHITE);
                    g.fillRoundRect(10, 6, 304, 34, 16, 16);
                } finally {
                    g.dispose();
                }
                BufferedImage image = target.getSnapshot();
                if (target.contentsLost()) continue;
                int missing = 0;
                for (int x = 12; x < 312; x++)
                    if (image.getRGB(x, 18) != Color.WHITE.getRGB()) missing++;
                if (missing != 0 || image.getRGB(0, 18) != Color.BLACK.getRGB())
                    throw new AssertionError("Bad mask fill, missing interior pixels: " + missing);
                System.out.println("PASS: Metal rounded rectangle fill");
                return;
            }
            throw new IllegalStateException("Surface lost on every attempt");
        } finally {
            target.flush();
        }
    }
}
