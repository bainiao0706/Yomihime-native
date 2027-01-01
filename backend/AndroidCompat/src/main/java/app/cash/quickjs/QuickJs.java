package app.cash.quickjs;

import org.graalvm.polyglot.*;

import java.io.Closeable;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;

public final class QuickJs implements Closeable {
    private static final long DEFAULT_TIMEOUT_MS = 30_000L;
    private static final ScheduledExecutorService WATCHDOG = Executors.newSingleThreadScheduledExecutor(r -> {
        Thread t = new Thread(r, "quickjs-watchdog");
        t.setDaemon(true);
        return t;
    });

    private final AtomicReference<Context> contextRef;
    private final long timeoutMs;

    public static QuickJs create() {
        return new QuickJs();
    }

    public QuickJs() {
        this(resolveTimeoutMs());
    }

    public QuickJs(long timeoutMs) {
        this.timeoutMs = timeoutMs > 0L ? timeoutMs : DEFAULT_TIMEOUT_MS;
        this.contextRef = new AtomicReference<>(Context
                .newBuilder("js")
                .allowHostAccess(HostAccess.EXPLICIT)
                .allowPolyglotAccess(PolyglotAccess.NONE)
                .allowHostClassLoading(false)
                .allowIO(false)
                .allowCreateThread(false)
                .allowNativeAccess(false)
                .build());
    }

    private static long resolveTimeoutMs() {
        String raw = System.getProperty("yomihime.quickjs.timeoutMs");
        if (raw != null && !raw.trim().isEmpty()) {
            try {
                long parsed = Long.parseLong(raw.trim());
                if (parsed > 0L) {
                    return parsed;
                }
            } catch (NumberFormatException ignored) {
            }
        }
        return DEFAULT_TIMEOUT_MS;
    }

    public Object evaluate(String script, String ignoredFileName) {
        return this.evaluate(script);
    }

    public Object evaluate(String script) {
        Context ctx = this.contextRef.get();
        if (ctx == null) {
            throw new QuickJsException("QuickJs context is closed", null);
        }
        AtomicBoolean finished = new AtomicBoolean(false);
        AtomicBoolean timedOut = new AtomicBoolean(false);
        ScheduledFuture<?> watchdogTask = WATCHDOG.schedule(() -> {
            if (finished.compareAndSet(false, true)) {
                timedOut.set(true);
                this.contextRef.compareAndSet(ctx, null);
                try {
                    ctx.close(true);
                } catch (Exception ignored) {
                }
            }
        }, timeoutMs, TimeUnit.MILLISECONDS);
        boolean entered = false;
        try {
            ctx.enter();
            entered = true;
            Value value = ctx.eval("js", script);
            return translateType(value);
        } catch (Exception exception) {
            if (timedOut.get()) {
                this.contextRef.compareAndSet(ctx, null);
                throw new QuickJsException("QuickJs execution timed out after " + timeoutMs + "ms", exception);
            }
            throw new QuickJsException(exception.getMessage(), exception);
        } finally {
            finished.set(true);
            watchdogTask.cancel(false);
            if (entered) {
                try {
                    ctx.leave();
                } catch (Exception ignored) {
                }
            }
        }
    }

    private Object translateType(Value obj) {
        if (obj.isBoolean()) {
            return obj.asBoolean();
        } else if (obj.hasArrayElements()) {
            if (obj.getArraySize() == 0) {
                return new int[0];
            } else {
                Value element = obj.getArrayElement(0);
                if (element.isBoolean()) {
                    return obj.as(boolean[].class);
                } else if (element.isNumber()) {
                    if (element.fitsInInt()) {
                        return obj.as(int[].class);
                    } else if (element.fitsInBigInteger()) {
                        return Arrays.stream(obj.as(BigInteger[].class)).map(BigInteger::longValue).toArray();
                    } else {
                        return obj.as(double[].class);
                    }
                } else if (element.isHostObject()) {
                    return obj.as(Object[].class);
                } else if (element.isString()) {
                    return obj.as(String[].class);
                }
            }
        } else if (obj.isNumber()) {
            if (obj.fitsInInt()) {
                return obj.asInt();
            } else if (obj.fitsInBigInteger()) {
                return obj.asBigInteger().longValue();
            } else {
                return obj.asDouble();
            }
        } else if (obj.isHostObject()) {
            return obj.asHostObject();
        } else if (obj.isString()) {
            return obj.asString();
        }
        return obj;
    }

    public byte[] compile(String sourceCode, String ignoredFileName) {
        return sourceCode.getBytes(StandardCharsets.UTF_8);
    }

    public Object execute(byte[] bytecode) {
        return this.evaluate(new String(bytecode, StandardCharsets.UTF_8));
    }

    public <T> void set(String name, Class<T> ignoredType, T object) {
        Context ctx = this.contextRef.get();
        if (ctx == null) {
            throw new QuickJsException("QuickJs context is closed", null);
        }
        ctx.enter();
        try {
            ctx.getBindings("js").putMember(name, object);
        } finally {
            try {
                ctx.leave();
            } catch (Exception ignored) {
            }
        }
    }

    @Override
    public void close() {
        Context ctx = this.contextRef.getAndSet(null);
        if (ctx != null) {
            ctx.close(true);
        }
    }
}
