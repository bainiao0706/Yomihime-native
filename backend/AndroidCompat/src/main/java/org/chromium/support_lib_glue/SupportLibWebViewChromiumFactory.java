// Copyright 2018 The Chromium Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package org.chromium.support_lib_glue;

import android.content.Context;
import android.net.Uri;
import android.webkit.ValueCallback;
import android.webkit.WebView;

import androidx.annotation.GuardedBy;
import androidx.annotation.IntDef;
import androidx.annotation.Nullable;
import androidx.annotation.VisibleForTesting;

import org.chromium.support_lib_boundary.WebViewProviderFactoryBoundaryInterface;
import org.chromium.support_lib_boundary.util.BoundaryInterfaceReflectionUtil;
import org.chromium.support_lib_boundary.util.Features;

import java.lang.reflect.InvocationHandler;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.function.BiConsumer;
import java.util.function.Consumer;

/** Support library glue version of WebViewChromiumFactoryProvider. */
public class SupportLibWebViewChromiumFactory implements WebViewProviderFactoryBoundaryInterface {
    // SupportLibWebkitToCompatConverterAdapter
    private final InvocationHandler mCompatConverterAdapter;
    private static volatile boolean useWebView2;

    public static void setUseWebView2(boolean enabled) {
        useWebView2 = enabled;
    }

    public static boolean isUseWebView2() {
        return useWebView2;
    }

    private static final String[] sWebViewSupportedFeatures =
            new String[] {
                Features.USER_AGENT_METADATA,
                Features.COOKIE_INTERCEPT,
                Features.JS_INJECTION_IN_FRAME_AND_WORLD,
                Features.DOCUMENT_START_SCRIPT,
                Features.WEB_MESSAGE_LISTENER,
                Features.WEB_MESSAGE_ARRAY_BUFFER,
                Features.MULTI_PROFILE,
                Features.CUSTOM_REQUEST_HEADERS,
            };

    public SupportLibWebViewChromiumFactory() {
        mCompatConverterAdapter =
                BoundaryInterfaceReflectionUtil.createInvocationHandlerFor(
                        new SupportLibWebkitToCompatConverterAdapter());
    }

    @Override
    public /* WebViewBuilderBoundaryInterface */ InvocationHandler getWebViewBuilder() {
        throw new RuntimeException("Not supported");
    }

    @Override
    public /* WebContentBoundaryInterface */ InvocationHandler buildWebContent(
            Consumer<BiConsumer<Integer, Object>> buildConfig) {
        throw new RuntimeException("Not supported");
    }

    @Override
    public /* WebViewProvider */ InvocationHandler createWebView(WebView webView) {
        if (useWebView2) {
            throw new UnsupportedOperationException("Not supported on WebView2");
        }
        return BoundaryInterfaceReflectionUtil.createInvocationHandlerFor(
                new SupportLibWebViewChromium(webView));
    }

    @Override
    public InvocationHandler getWebkitToCompatConverter() {
        return mCompatConverterAdapter;
    }

    @Override
    public InvocationHandler getStatics() {
        throw new RuntimeException("Not supported");
    }

    @VisibleForTesting
    public static String[] assembleSupportedFeatures() {
        throw new RuntimeException("Not supported");
    }

    @Override
    public String[] getSupportedFeatures() {
        // WebView2 shares KcefWebSettings, but cannot use the KCEF-only
        // SupportLibWebViewChromium view adapter or its isolated worlds.
        if (useWebView2) return new String[] {Features.USER_AGENT_METADATA};
        return sWebViewSupportedFeatures.clone();
    }

    @Override
    public InvocationHandler getServiceWorkerController() {
        throw new RuntimeException("Not supported");
    }

    @Override
    public InvocationHandler getTracingController() {
        throw new RuntimeException("Not supported");
    }

    @Override
    public InvocationHandler getProxyController() {
        throw new RuntimeException("Not supported");
    }

    @Override
    public InvocationHandler getDropDataProvider() {
        throw new RuntimeException("Not supported");
    }

    @Override
    public InvocationHandler getProfileStore() {
        throw new RuntimeException("Not supported");
    }

    @Override
    public void startUpWebView(
            Consumer<BiConsumer<Integer, Object>> config,
            Consumer<Consumer<BiConsumer<Integer, Object>>> onSuccess,
            Consumer<Consumer<BiConsumer<Integer, Object>>> onFailure) {
        throw new RuntimeException("Not supported");
    }

    @Override
    public void startUpWebView(
            /* WebViewStartUpConfig */ InvocationHandler configInvoHandler,
            /* WebViewStartUpCallback */ InvocationHandler callbackInvoHandler) {
        throw new RuntimeException("Not supported");
    }
}
