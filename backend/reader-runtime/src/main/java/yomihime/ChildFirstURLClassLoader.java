package yomihime;

import java.net.URL;
import java.net.URLClassLoader;

class ChildFirstURLClassLoader extends URLClassLoader {
    private static final String[] PARENT_FIRST_PREFIXES = {
        "java.",
        "javax.",
        "sun.",
        "com.sun.",
        "jdk.",
        "org.w3c.",
        "org.xml.",
        "org.ietf.",
        "org.omg.",
        "org.koin.",
        "org.json.",
        "kotlin.",
        "kotlinx.",
        "android.",
        "androidx.",
        "eu.kanade.tachiyomi.",
        "okhttp3.",
        "okio.",
        "org.jsoup.",
        "rx.",
        "org.slf4j.",
        "ch.qos.logback.",
        "org.bouncycastle.",
        "com.android.apksig.",
        "xyz.nulldev.",
        "suwayomi.",
        "uy.kohesive.",
        "yomihime.",
        "app.cash.quickjs.",
        "org.graalvm.",
        "com.oracle.",
    };

    static {
        ClassLoader.registerAsParallelCapable();
    }

    ChildFirstURLClassLoader(URL[] urls, ClassLoader parent) {
        super(urls, parent);
    }

    private static boolean isParentFirst(String name) {
        for (String prefix : PARENT_FIRST_PREFIXES) {
            if (name.startsWith(prefix)) {
                return true;
            }
        }
        return false;
    }

    @Override
    protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
        if (isParentFirst(name)) {
            return super.loadClass(name, resolve);
        }
        synchronized (getClassLoadingLock(name)) {
            Class<?> clazz = findLoadedClass(name);
            if (clazz == null) {
                try {
                    clazz = findClass(name);
                } catch (ClassNotFoundException ignored) {
                    // Fall back to parent class loader.
                }
            }
            if (clazz != null) {
                if (resolve) {
                    resolveClass(clazz);
                }
                return clazz;
            }
            return super.loadClass(name, resolve);
        }
    }
}
