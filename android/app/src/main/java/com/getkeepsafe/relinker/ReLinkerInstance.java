package com.getkeepsafe.relinker;

import android.content.Context;

public final class ReLinkerInstance {
    ReLinkerInstance() {}

    public void loadLibrary(Context context, String library) {
        System.loadLibrary(library);
    }
}
