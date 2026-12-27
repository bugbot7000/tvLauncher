package in.amadi;

/**
 * Reads or sets one of the start-up program's settings through the maker's own service, the way the
 * maker's menu does. Run as root by app_process with VsFallbackHome.apk (the maker's classes) on the class path:
 * Env get NAME | Env set NAME VALUE. Prints "NAME=value" as read back.
 */
public final class Env {
    public static void main(String[] a) {
        try {
            Class<?> t = Class.forName("com.mediatek.twoworlds.factory.MtkTvFApiSystem");
            Object s = t.getMethod("getInstance").invoke(null);
            if (a[0].equals("set")) {
                Object r = t.getMethod("setEmmcEnvVar", String.class, String.class).invoke(s, a[1], a[2]);
                System.out.println("set " + r);
            }
            System.out.println(a[1] + "=" + t.getMethod("getEmmcEnvVar", String.class).invoke(s, a[1]));
        } catch (Throwable e) {
            System.out.println("error " + (e.getCause() != null ? e.getCause() : e));
        }
        System.out.flush();
        Runtime.getRuntime().halt(0);
    }
}
