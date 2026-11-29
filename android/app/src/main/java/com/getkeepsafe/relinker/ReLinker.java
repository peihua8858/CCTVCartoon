package com.getkeepsafe.relinker;

import android.content.Context;

public final class ReLinker {
    public interface Logger {
        void log(String message);

        void log(String message, Throwable throwable);

        void log(Throwable throwable);
    }

    private static final ReLinkerInstance INSTANCE = new ReLinkerInstance();

    private ReLinker() {}

    public static ReLinkerInstance log(Logger logger) {
        return INSTANCE;
    }
}
