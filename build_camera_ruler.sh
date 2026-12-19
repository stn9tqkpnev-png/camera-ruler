#!/data/data/com.termux/files/usr/bin/bash
# AR定規: ARCoreで始点と終点をタップして長さを測る
set -e
D="$HOME/ar-ruler-app"
mkdir -p "$D/res/values" "$D/res/mipmap"
rm -rf "$D/src" "$D/assets" "$D/lib"
mkdir -p "$D/src/com/workbenchnote/arruler"
cd "$D"

echo "== 必要な道具を確認 =="
NEED=""
command -v javac >/dev/null 2>&1 || NEED="$NEED openjdk-17"
command -v aapt2 >/dev/null 2>&1 || NEED="$NEED aapt2"
command -v d8 >/dev/null 2>&1 || NEED="$NEED d8"
command -v apksigner >/dev/null 2>&1 || NEED="$NEED apksigner"
command -v zip >/dev/null 2>&1 || NEED="$NEED zip"
if [ -n "$NEED" ]; then
    pkg install -y $NEED
fi
pkg install -y zipalign >/dev/null 2>&1 || true

echo "== ソース生成 =="
cat > AndroidManifest.xml <<'EOF_0'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="com.workbenchnote.arruler"
    android:versionCode="84"
    android:versionName="1.6">
    <uses-permission android:name="android.permission.CAMERA" />
    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="28" />
    <uses-feature android:name="android.hardware.camera.ar" android:required="true" />
    <uses-feature android:glEsVersion="0x00030000" android:required="true" />
    <queries>
        <package android:name="com.google.ar.core" />
        <package android:name="com.android.vending" />
    </queries>
    <application android:hasFragileUserData="true"
        android:label="カメラ定規"
        android:icon="@mipmap/icon"
        android:extractNativeLibs="true"
        android:theme="@android:style/Theme.Material.NoActionBar">
        <meta-data android:name="com.google.ar.core" android:value="required" />
        <meta-data android:name="com.google.ar.core.min_apk_version" android:value="242040000" />
        <activity android:name="com.google.ar.core.InstallActivity"
            android:configChanges="keyboardHidden|orientation|screenSize"
            android:excludeFromRecents="true" android:exported="false"
            android:launchMode="singleTop"
            android:theme="@android:style/Theme.Material.Light.Dialog.Alert" />
        <activity android:name=".MainActivity" android:exported="true"
            android:screenOrientation="portrait"
            android:configChanges="orientation|screenSize">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
        <activity android:name=".ArchiveActivity" android:exported="false" />
    </application>
</manifest>
EOF_0
cat > res/values/strings.xml <<'EOF_1'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string name="app_name">AR定規</string>
</resources>
EOF_1
cat > src/com/workbenchnote/arruler/MainActivity.java <<'EOF_2'
package com.workbenchnote.arruler;

import android.Manifest;
import android.app.Activity;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.opengl.GLES11Ext;
import android.opengl.GLES20;
import android.opengl.GLSurfaceView;
import android.opengl.Matrix;
import android.os.Build;
import android.os.Bundle;
import android.os.Environment;
import android.os.Handler;
import android.os.Looper;
import android.provider.MediaStore;
import android.view.Gravity;
import android.view.PixelCopy;
import android.view.View;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import com.google.ar.core.Anchor;
import com.google.ar.core.ArCoreApk;
import com.google.ar.core.Camera;
import com.google.ar.core.Config;
import com.google.ar.core.Frame;
import com.google.ar.core.HitResult;
import com.google.ar.core.Plane;
import com.google.ar.core.Point;
import com.google.ar.core.Pose;
import com.google.ar.core.Session;
import com.google.ar.core.TrackingState;

import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;

import javax.microedition.khronos.egl.EGLConfig;
import javax.microedition.khronos.opengles.GL10;

public class MainActivity extends Activity {
    private static final int YELLOW = Color.rgb(255, 196, 0);
    private static final int NAVY = Color.rgb(20, 33, 61);
    private static final int ORANGE = Color.rgb(232, 72, 12);
    private static final int CREAM = Color.rgb(255, 246, 236);
    private static final int[] LINE_COLORS = {
            Color.rgb(230, 30, 30), Color.rgb(240, 110, 0), Color.rgb(255, 196, 0),
            Color.rgb(0, 170, 255), Color.rgb(0, 200, 120), Color.WHITE};
    private static final int BLUE = Color.rgb(41, 98, 255);
    private static final String[] UNIT_NAMES = {"mm", "cm", "m", "in", "ft", "yd"};
    private static final float[] UNIT_FACTOR = {1000f, 100f, 1f, 39.3701f, 3.28084f, 1.09361f};
    private static final String[][] MODES = {
            {"line", "ライン", "／"}, {"height", "高さ", "↕"}, {"angle", "角度", "∠"},
            {"distance", "距離", "◎"}, {"polyline", "ポリライン", "⤴"},
            {"rectangle", "長方形", "▭"}, {"circle", "円", "○"},
            {"area", "面積", "△"}, {"volume", "体積", "▦"}
    };

    private GLSurfaceView glView;
    private Button flashButton;
    private ReticleView reticleView;
    private Button modeButton;
    private Button finishButton;
    private LinearLayout modeMenu;
    private LinearLayout settingsPanel;
    private final List<Button> modeButtons = new ArrayList<>();
    private final List<View> tapBlockers = new ArrayList<>();
    private volatile int lineColor = Color.rgb(230, 30, 30);
    private volatile int reticleColor = Color.WHITE;
    private volatile int labelAlpha = 140;
    private volatile int lineWidth = 4;
    private volatile int pointSize = 18;
    private final TextView[] labels = new TextView[28];
    private final int[] labelWidths = new int[28];
    private String labelSignature = "";
    private Session session;
    private boolean installRequested = false;
    private boolean flashOn = false;
    private final Renderer renderer = new Renderer();
    private volatile String mode = "line";

    private boolean inside(View view, float x, float y) {
        return view.getVisibility() == View.VISIBLE
                && x >= view.getX() && x <= view.getX() + view.getWidth()
                && y >= view.getY() && y <= view.getY() + view.getHeight();
    }

    private int dp(float v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    private GradientDrawable shape(int color, float radiusDp) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(color);
        d.setCornerRadius(dp(radiusDp));
        return d;
    }

    private Button circleButton(String text, int bg, int fg, int sizeDp, float textSp) {
        Button b = new Button(this);
        b.setText(text);
        b.setTextColor(fg);
        b.setTextSize(textSp);
        b.setAllCaps(false);
        b.setPadding(0, 0, 0, 0);
        b.setBackground(shape(bg, sizeDp / 2f));
        b.setLayoutParams(new FrameLayout.LayoutParams(dp(sizeDp), dp(sizeDp)));
        return b;
    }

    private FrameLayout.LayoutParams atSize(int gravity, int left, int top, int right,
                                            int bottom, int sizeDp) {
        FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(dp(sizeDp), dp(sizeDp));
        lp.gravity = gravity;
        lp.setMargins(dp(left), dp(top), dp(right), dp(bottom));
        return lp;
    }

    private FrameLayout.LayoutParams at(int gravity, int left, int top, int right, int bottom) {
        FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT);
        lp.gravity = gravity;
        lp.setMargins(dp(left), dp(top), dp(right), dp(bottom));
        return lp;
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        getWindow().addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        Thread.setDefaultUncaughtExceptionHandler((thread, error) -> {
            try {
                java.io.StringWriter sw = new java.io.StringWriter();
                error.printStackTrace(new java.io.PrintWriter(sw));
                ContentValues values = new ContentValues();
                values.put(MediaStore.Downloads.DISPLAY_NAME, "ar-ruler-crash.txt");
                values.put(MediaStore.Downloads.MIME_TYPE, "text/plain");
                values.put(MediaStore.Downloads.RELATIVE_PATH, "Download");
                Uri uri = getContentResolver().insert(
                        MediaStore.Downloads.EXTERNAL_CONTENT_URI, values);
                OutputStream out = getContentResolver().openOutputStream(uri);
                out.write(sw.toString().getBytes("UTF-8"));
                out.close();
            } catch (Exception ignored) {
            }
            android.os.Process.killProcess(android.os.Process.myPid());
        });
        android.content.SharedPreferences prefs = getSharedPreferences("settings", MODE_PRIVATE);
        lineColor = prefs.getInt("lineColor", lineColor);
        reticleColor = prefs.getInt("reticleColor", reticleColor);
        labelAlpha = prefs.getInt("labelAlpha", labelAlpha);
        lineWidth = prefs.getInt("lineWidth", lineWidth);
        pointSize = prefs.getInt("pointSize", pointSize);
        FrameLayout root = new FrameLayout(this);
        glView = new GLSurfaceView(this);
        glView.setEGLContextClientVersion(2);
        glView.setEGLConfigChooser(new MultisampleConfigChooser());
        glView.setRenderer(renderer);
        glView.setRenderMode(GLSurfaceView.RENDERMODE_CONTINUOUSLY);
        root.addView(glView, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));
        reticleView = new ReticleView(this);
        root.addView(reticleView, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));

        Button settings = circleButton("⚙", NAVY, CREAM, 36, 16);
        settings.setOnClickListener(v -> {
            settingsPanel.setVisibility(settingsPanel.getVisibility() == View.VISIBLE
                    ? View.GONE : View.VISIBLE);
            modeMenu.setVisibility(View.GONE);
        });
        root.addView(settings, atSize(Gravity.TOP | Gravity.START, 14, 36, 0, 0, 36));
        tapBlockers.add(settings);

        flashButton = circleButton("⚡", CREAM, ORANGE, 36, 15);
        flashButton.setOnClickListener(v -> {
            flashOn = !flashOn;
            flashButton.setBackground(shape(flashOn ? YELLOW : CREAM, 18));
            applyConfig();
        });
        root.addView(flashButton, atSize(Gravity.TOP | Gravity.END, 0, 36, 14, 0, 36));
        tapBlockers.add(flashButton);

        Button project = new Button(this);
        project.setText("保存した測定");
        project.setTextColor(Color.WHITE);
        project.setTextSize(12);
        project.setAllCaps(false);
        project.setPadding(dp(12), 0, dp(12), 0);
        project.setBackground(shape(ORANGE, 16));
        project.setOnClickListener(v ->
                startActivity(new Intent(this, ArchiveActivity.class)));
        FrameLayout.LayoutParams projLp = at(Gravity.TOP | Gravity.END, 0, 80, 14, 0);
        projLp.height = dp(32);
        root.addView(project, projLp);
        tapBlockers.add(project);

        settingsPanel = buildSettingsPanel(prefs);
        settingsPanel.setVisibility(View.GONE);
        FrameLayout.LayoutParams setLp = at(Gravity.TOP | Gravity.START, 14, 80, 0, 0);
        setLp.width = dp(292);
        root.addView(settingsPanel, setLp);

        for (int i = 0; i < labels.length; i++) {
            TextView t = new TextView(this);
            t.setTextColor(Color.WHITE);
            t.setTextSize(14);
            t.setGravity(Gravity.CENTER);
            t.setPadding(dp(10), dp(3), dp(10), dp(3));
            t.setVisibility(View.GONE);
            labels[i] = t;
            root.addView(t, new FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                    FrameLayout.LayoutParams.WRAP_CONTENT));
        }

        modeMenu = new LinearLayout(this);
        modeMenu.setOrientation(LinearLayout.VERTICAL);
        modeMenu.setPadding(dp(8), dp(8), dp(8), dp(8));
        modeMenu.setBackground(shape(Color.argb(245, 20, 33, 61), 20));
        modeMenu.setVisibility(View.GONE);
        for (String[] def : MODES) {
            Button b = new Button(this);
            b.setText(def[1]);
            b.setTextSize(15);
            b.setAllCaps(false);
            LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, dp(42));
            blp.setMargins(0, dp(2), 0, dp(2));
            b.setLayoutParams(blp);
            b.setOnClickListener(v -> {
                mode = def[0];
                renderer.reset();
                refreshModeButtons();
                modeMenu.setVisibility(View.GONE);
            });
            modeButtons.add(b);
            modeMenu.addView(b);
        }
        FrameLayout.LayoutParams menuLp = at(Gravity.BOTTOM | Gravity.START, 14, 0, 0, 104);
        menuLp.width = dp(150);
        root.addView(modeMenu, menuLp);

        modeButton = new Button(this);
        modeButton.setTextSize(15);
        modeButton.setAllCaps(false);
        modeButton.setTextColor(NAVY);
        modeButton.setBackground(shape(CREAM, 26));
        modeButton.setOnClickListener(v -> {
            modeMenu.setVisibility(modeMenu.getVisibility() == View.VISIBLE
                    ? View.GONE : View.VISIBLE);
            settingsPanel.setVisibility(View.GONE);
        });
        FrameLayout.LayoutParams modeLp = at(Gravity.BOTTOM | Gravity.START, 14, 0, 0, 30);
        modeLp.width = dp(130);
        modeLp.height = dp(52);
        root.addView(modeButton, modeLp);
        tapBlockers.add(modeButton);

        View undo = new View(this) {
            @Override
            protected void onDraw(android.graphics.Canvas canvas) {
                super.onDraw(canvas);
                float cx = getWidth() / 2f;
                float cy = getHeight() / 2f;
                android.graphics.Paint paint = new android.graphics.Paint(
                        android.graphics.Paint.ANTI_ALIAS_FLAG);
                paint.setColor(NAVY);
                paint.setStrokeWidth(dp(4));
                paint.setStrokeCap(android.graphics.Paint.Cap.ROUND);
                canvas.drawLine(cx - dp(6), cy, cx + dp(13), cy, paint);
                android.graphics.Path head = new android.graphics.Path();
                head.moveTo(cx - dp(15), cy);
                head.lineTo(cx - dp(3), cy - dp(8));
                head.lineTo(cx - dp(3), cy + dp(8));
                head.close();
                paint.setStyle(android.graphics.Paint.Style.FILL);
                canvas.drawPath(head, paint);
            }
        };
        undo.setBackground(shape(CREAM, 26));
        undo.setClickable(true);
        undo.setOnClickListener(v -> renderer.undo());
        root.addView(undo, atSize(Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL, 0, 0, 0, 30, 52));
        tapBlockers.add(undo);

        finishButton = new Button(this);
        Button finish = finishButton;
        finish.setText("完了");
        finish.setTextColor(Color.WHITE);
        finish.setTextSize(15);
        finish.setAllCaps(false);
        finish.setBackground(shape(ORANGE, 26));
        finish.setOnClickListener(v -> renderer.finishMeasurement());
        FrameLayout.LayoutParams finishLp = at(Gravity.BOTTOM | Gravity.END, 0, 0, 14, 94);
        finishLp.width = dp(76);
        finishLp.height = dp(44);
        root.addView(finish, finishLp);
        tapBlockers.add(finish);

        Button save = new Button(this);
        save.setText("保存");
        save.setTextColor(CREAM);
        save.setTextSize(15);
        save.setAllCaps(false);
        save.setBackground(shape(NAVY, 26));
        save.setOnClickListener(v -> capture());
        FrameLayout.LayoutParams saveLp = at(Gravity.BOTTOM | Gravity.END, 0, 0, 14, 30);
        saveLp.width = dp(76);
        saveLp.height = dp(52);
        root.addView(save, saveLp);
        tapBlockers.add(save);

        reticleView.setOnTouchListener((v, e) -> {
            if (e.getAction() == android.view.MotionEvent.ACTION_DOWN) {
                float x = e.getX();
                float y = e.getY();
                boolean menuOpen = settingsPanel.getVisibility() == View.VISIBLE
                        || modeMenu.getVisibility() == View.VISIBLE;
                if (!inside(settingsPanel, x, y)) settingsPanel.setVisibility(View.GONE);
                if (!inside(modeMenu, x, y)) modeMenu.setVisibility(View.GONE);
                boolean onButton = false;
                for (View blocker : tapBlockers) {
                    if (inside(blocker, x, y)) { onButton = true; break; }
                }
                if (!menuOpen && !onButton
                        && !inside(settingsPanel, x, y) && !inside(modeMenu, x, y)) {
                    renderer.addCenter();
                }
            }
            return false;
        });
        reticleView.bringToFront();
        setContentView(root);
        refreshModeButtons();
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.CAMERA}, 1);
        }
    }

    private void refreshModeButtons() {
        for (int i = 0; i < MODES.length; i++) {
            boolean selected = MODES[i][0].equals(mode);
            Button b = modeButtons.get(i);
            b.setBackground(shape(selected ? ORANGE : Color.TRANSPARENT, 20));
            b.setTextColor(Color.WHITE);
            if (selected) modeButton.setText(MODES[i][1] + " ▴");
        }
        if (finishButton != null) {
            finishButton.setVisibility(
                    "polyline".equals(mode) || "area".equals(mode) || "volume".equals(mode)
                            ? View.VISIBLE : View.GONE);
        }
    }

    private LinearLayout buildSettingsPanel(android.content.SharedPreferences prefs) {
        LinearLayout panel = new LinearLayout(this);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setPadding(dp(16), dp(12), dp(16), dp(16));
        panel.setBackground(shape(Color.argb(248, 20, 33, 61), 20));
        TextView title = new TextView(this);
        title.setText("設定");
        title.setTextColor(CREAM);
        title.setTextSize(18);
        panel.addView(title);
        panel.addView(settingLabel("線と数値の色"));
        panel.addView(colorButton(prefs, true));
        panel.addView(settingLabel("照準の色"));
        panel.addView(colorButton(prefs, false));
        panel.addView(settingLabel("数値の透過率"));
        android.widget.SeekBar alphaBar = new android.widget.SeekBar(this);
        alphaBar.setMax(255);
        alphaBar.setProgress(labelAlpha);
        alphaBar.setOnSeekBarChangeListener(new android.widget.SeekBar.OnSeekBarChangeListener() {
            public void onProgressChanged(android.widget.SeekBar bar, int value, boolean fromUser) {
                labelAlpha = value;
                labelSignature = "";
            }
            public void onStartTrackingTouch(android.widget.SeekBar bar) {}
            public void onStopTrackingTouch(android.widget.SeekBar bar) {
                prefs.edit().putInt("labelAlpha", labelAlpha).apply();
            }
        });
        panel.addView(alphaBar);
        panel.addView(settingLabel("線の太さ"));
        panel.addView(choiceRow(new String[]{"細い", "普通", "太い"}, new int[]{2, 4, 7},
                lineWidth, v -> {
                    lineWidth = v;
                    prefs.edit().putInt("lineWidth", v).apply();
                }));
        panel.addView(settingLabel("点の大きさ"));
        panel.addView(choiceRow(new String[]{"小", "中", "大"}, new int[]{12, 18, 28},
                pointSize, v -> {
                    pointSize = v;
                    prefs.edit().putInt("pointSize", v).apply();
                }));
        return panel;
    }

    private Button colorButton(android.content.SharedPreferences prefs, boolean forLine) {
        Button b = new Button(this);
        b.setAllCaps(false);
        b.setTextSize(14);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(dp(72), dp(36));
        lp.setMargins(0, dp(4), 0, dp(8));
        b.setLayoutParams(lp);
        Runnable refresh = () -> {
            int color = forLine ? lineColor : reticleColor;
            b.setBackground(shape(color, 12));
            b.setText("");
        };
        refresh.run();
        b.setOnClickListener(v -> showColorDialog(prefs, forLine, refresh));
        return b;
    }

    private void showColorDialog(android.content.SharedPreferences prefs,
                                 boolean forLine, Runnable refreshButton) {
        int initial = forLine ? lineColor : reticleColor;
        final int[] rgb = {Color.red(initial), Color.green(initial), Color.blue(initial)};
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(dp(18), dp(8), dp(18), 0);
        final TextView sample = new TextView(this);
        sample.setGravity(Gravity.CENTER);
        box.addView(sample, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, dp(48)));
        final android.widget.SeekBar[] sliders = new android.widget.SeekBar[3];
        String[] names = {"赤", "緑", "青"};
        final Runnable refresh = () -> {
            int color = Color.rgb(rgb[0], rgb[1], rgb[2]);
            sample.setBackground(shape(color, 8));
            sample.setText("");
        };
        for (int i = 0; i < 3; i++) {
            final int idx = i;
            LinearLayout row = new LinearLayout(this);
            row.setGravity(Gravity.CENTER_VERTICAL);
            TextView lab = new TextView(this);
            lab.setText(names[i]);
            row.addView(lab, new LinearLayout.LayoutParams(dp(36),
                    LinearLayout.LayoutParams.WRAP_CONTENT));
            android.widget.SeekBar seek = new android.widget.SeekBar(this);
            seek.setMax(255);
            seek.setProgress(rgb[i]);
            sliders[i] = seek;
            seek.setOnSeekBarChangeListener(
                    new android.widget.SeekBar.OnSeekBarChangeListener() {
                        public void onProgressChanged(android.widget.SeekBar bar,
                                                      int value, boolean fromUser) {
                            rgb[idx] = value;
                            refresh.run();
                        }
                        public void onStartTrackingTouch(android.widget.SeekBar bar) {}
                        public void onStopTrackingTouch(android.widget.SeekBar bar) {}
                    });
            row.addView(seek, new LinearLayout.LayoutParams(0,
                    LinearLayout.LayoutParams.WRAP_CONTENT, 1f));
            box.addView(row);
        }
        int[] palette = {Color.WHITE, Color.rgb(200, 208, 220), Color.rgb(85, 95, 110),
                Color.BLACK, Color.rgb(255, 193, 7), Color.rgb(232, 72, 12),
                Color.rgb(211, 47, 47), Color.rgb(233, 30, 99), Color.rgb(156, 39, 176),
                Color.rgb(21, 101, 192), Color.rgb(0, 150, 136), Color.rgb(67, 160, 71)};
        LinearLayout grid = new LinearLayout(this);
        grid.setOrientation(LinearLayout.VERTICAL);
        for (int r = 0; r < 2; r++) {
            LinearLayout row = new LinearLayout(this);
            for (int c = 0; c < 6; c++) {
                final int color = palette[r * 6 + c];
                Button swatch = new Button(this);
                swatch.setBackground(shape(color, 6));
                LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, dp(40), 1f);
                lp.setMargins(dp(3), dp(3), dp(3), dp(3));
                swatch.setLayoutParams(lp);
                swatch.setOnClickListener(v -> {
                    rgb[0] = Color.red(color);
                    rgb[1] = Color.green(color);
                    rgb[2] = Color.blue(color);
                    for (int j = 0; j < 3; j++) sliders[j].setProgress(rgb[j]);
                    refresh.run();
                });
                row.addView(swatch);
            }
            grid.addView(row);
        }
        box.addView(grid);
        refresh.run();
        new android.app.AlertDialog.Builder(this)
                .setTitle(forLine ? "線と数値の色" : "照準の色")
                .setView(box)
                .setPositiveButton("決定", (d, which) -> {
                    int color = Color.rgb(rgb[0], rgb[1], rgb[2]);
                    if (forLine) {
                        lineColor = color;
                        labelSignature = "";
                        prefs.edit().putInt("lineColor", color).apply();
                    } else {
                        reticleColor = color;
                        reticleView.invalidate();
                        prefs.edit().putInt("reticleColor", color).apply();
                    }
                    refreshButton.run();
                })
                .setNegativeButton("キャンセル", null)
                .show();
    }

    private TextView settingLabel(String text) {
        TextView t = new TextView(this);
        t.setText(text);
        t.setTextColor(CREAM);
        t.setTextSize(15);
        t.setPadding(0, dp(12), 0, dp(2));
        return t;
    }

    private interface IntChoice { void pick(int value); }

    private LinearLayout choiceRow(String[] names, int[] values, int current, IntChoice choice) {
        LinearLayout row = new LinearLayout(this);
        List<Button> buttons = new ArrayList<>();
        for (int i = 0; i < names.length; i++) {
            final int value = values[i];
            Button b = new Button(this);
            b.setText(names[i]);
            b.setTextSize(14);
            b.setAllCaps(false);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, dp(40), 1f);
            lp.setMargins(dp(3), dp(4), dp(3), dp(4));
            b.setLayoutParams(lp);
            b.setBackground(shape(value == current ? ORANGE : CREAM, 20));
            b.setTextColor(value == current ? Color.WHITE : NAVY);
            b.setOnClickListener(v -> {
                choice.pick(value);
                for (int j = 0; j < buttons.size(); j++) {
                    boolean sel = values[j] == value;
                    buttons.get(j).setBackground(shape(sel ? ORANGE : CREAM, 20));
                    buttons.get(j).setTextColor(sel ? Color.WHITE : NAVY);
                }
            });
            buttons.add(b);
            row.addView(b);
        }
        return row;
    }


    private String fmt(float meters) {
        if (meters < 0.01f) return String.format(Locale.JAPAN, "%.0f mm", meters * 1000f);
        if (meters < 1f) return String.format(Locale.JAPAN, "%.1f cm", meters * 100f);
        return String.format(Locale.JAPAN, "%.2f m", meters);
    }

    private String fmtArea(double squareMeters) {
        double cm2 = squareMeters * 10000;
        if (cm2 < 10000) return String.format(Locale.JAPAN,
                cm2 >= 100 ? "%.0f cm²" : "%.1f cm²", cm2);
        return String.format(Locale.JAPAN, "%.2f m²", squareMeters);
    }

    private String fmtVolume(double cubicMeters) {
        double cm3 = cubicMeters * 1000000;
        if (cm3 < 1000000) return String.format(Locale.JAPAN,
                cm3 >= 100 ? "%.0f cm³" : "%.1f cm³", cm3);
        return String.format(Locale.JAPAN, "%.3f m³", cubicMeters);
    }

    private static class LabelItem {
        final String text;
        final float x;
        final float y;
        final boolean blue;
        LabelItem(String text, float x, float y, boolean blue) {
            this.text = text;
            this.x = x;
            this.y = y;
            this.blue = blue;
        }
    }

    private void showLabels(List<LabelItem> items) {
        final List<LabelItem> shown = items.size() > labels.length
                ? items.subList(items.size() - labels.length, items.size()) : items;
        StringBuilder sb = new StringBuilder();
        sb.append(lineColor).append('|');
        for (LabelItem item : shown) {
            sb.append(item.text).append('@')
                    .append(Math.round(item.x)).append(',')
                    .append(Math.round(item.y)).append(item.blue ? 'B' : 'Y').append(';');
        }
        String signature = sb.toString();
        if (signature.equals(labelSignature)) return;
        labelSignature = signature;
        runOnUiThread(() -> {
            for (int i = 0; i < labels.length; i++) {
                if (i < shown.size()) {
                    LabelItem item = shown.get(i);
                    TextView t = labels[i];
                    int bg = item.blue ? BLUE : lineColor;
                    t.setBackground(shape(Color.argb(labelAlpha, Color.red(bg),
                            Color.green(bg), Color.blue(bg)), 14));
                    if (!item.text.equals(t.getText().toString())) {
                        t.setText(item.text);
                        t.measure(View.MeasureSpec.UNSPECIFIED, View.MeasureSpec.UNSPECIFIED);
                        labelWidths[i] = t.getMeasuredWidth();
                    }
                    float maxX = Math.max(dp(4), glView.getWidth() - labelWidths[i] - dp(4));
                    float targetX = Math.max(dp(4), Math.min(maxX, item.x - labelWidths[i] / 2f));
                    float maxY = Math.max(dp(90), glView.getHeight() - dp(170));
                    float targetY = Math.max(dp(90), Math.min(maxY, item.y - dp(item.blue ? 120 : 44)));
                    if (t.getVisibility() != View.VISIBLE
                            || Math.abs(t.getX() - targetX) > dp(80)
                            || Math.abs(t.getY() - targetY) > dp(80)) {
                        t.setX(targetX);
                        t.setY(targetY);
                    } else {
                        t.setX(t.getX() + (targetX - t.getX()) * 0.55f);
                        t.setY(t.getY() + (targetY - t.getY()) * 0.55f);
                    }
                    t.setVisibility(View.VISIBLE);
                } else {
                    labels[i].setVisibility(View.GONE);
                }
            }
        });
    }

    private void capture() {
        if (glView.getWidth() == 0 || glView.getHeight() == 0) return;
        Bitmap bitmap = Bitmap.createBitmap(glView.getWidth(), glView.getHeight(),
                Bitmap.Config.ARGB_8888);
        PixelCopy.request(glView, bitmap, result -> {
            if (result != PixelCopy.SUCCESS) {
                Toast.makeText(this, "撮影に失敗しました", Toast.LENGTH_SHORT).show();
                return;
            }
            String summary = renderer.summary;
            if (summary == null || summary.isEmpty()) {
                Toast.makeText(this, "測定してから保存してください", Toast.LENGTH_SHORT).show();
                return;
            }
            Canvas labelCanvas = new Canvas(bitmap);
            for (TextView label : labels) {
                if (label.getVisibility() == View.VISIBLE) {
                    labelCanvas.save();
                    labelCanvas.translate(label.getX(), label.getY());
                    label.draw(labelCanvas);
                    labelCanvas.restore();
                }
            }
            drawSummary(bitmap, summary);
            Uri uri = saveBitmap(bitmap);
            if (uri == null) {
                Toast.makeText(this, "保存に失敗しました", Toast.LENGTH_SHORT).show();
                return;
            }
            String stamp = new SimpleDateFormat("yyyy/MM/dd HH:mm", Locale.JAPAN)
                    .format(new Date());
            android.content.SharedPreferences prefs =
                    getSharedPreferences("archive", MODE_PRIVATE);
            String old = prefs.getString("items", "");
            String entry = stamp + "  " + summary + "\t" + uri;
            prefs.edit().putString("items", old.isEmpty() ? entry : old + "\n" + entry).apply();
            Toast.makeText(this, "Pictures/カメラ定規 に保存しました", Toast.LENGTH_SHORT).show();
        }, new Handler(Looper.getMainLooper()));
    }

    private void drawSummary(Bitmap bitmap, String summary) {
        Canvas canvas = new Canvas(bitmap);
        Paint bg = new Paint();
        bg.setColor(Color.argb(170, 0, 0, 0));
        Paint text = new Paint(Paint.ANTI_ALIAS_FLAG);
        text.setColor(Color.WHITE);
        text.setTextSize(Math.max(36f, bitmap.getWidth() / 24f));
        float lineHeight = text.getTextSize() * 1.35f;
        List<String> lines = new ArrayList<>();
        String rest = summary;
        while (!rest.isEmpty()) {
            int count = text.breakText(rest, true, bitmap.getWidth() - 64, null);
            if (count <= 0) break;
            lines.add(rest.substring(0, count));
            rest = rest.substring(count);
        }
        float top = bitmap.getHeight() - lineHeight * lines.size() - 48;
        canvas.drawRect(0, top - 24, bitmap.getWidth(), bitmap.getHeight(), bg);
        for (int i = 0; i < lines.size(); i++) {
            canvas.drawText(lines.get(i), 32, top + lineHeight * (i + 0.8f), text);
        }
    }

    private Uri saveBitmap(Bitmap bitmap) {
        String name = "カメラ定規_" + new SimpleDateFormat("yyyyMMdd_HHmmss", Locale.JAPAN)
                .format(new Date()) + ".jpg";
        ContentValues values = new ContentValues();
        values.put(MediaStore.Images.Media.DISPLAY_NAME, name);
        values.put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg");
        if (Build.VERSION.SDK_INT >= 29) {
            values.put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/カメラ定規");
            values.put(MediaStore.Images.Media.IS_PENDING, 1);
        } else {
            java.io.File dir = new java.io.File(
                    Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
                    "カメラ定規");
            dir.mkdirs();
            values.put(MediaStore.Images.Media.DATA, new java.io.File(dir, name).getAbsolutePath());
        }
        Uri uri = getContentResolver().insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values);
        if (uri == null) return null;
        try (OutputStream out = getContentResolver().openOutputStream(uri)) {
            if (out == null) return null;
            bitmap.compress(Bitmap.CompressFormat.JPEG, 92, out);
        } catch (Exception e) {
            return null;
        }
        if (Build.VERSION.SDK_INT >= 29) {
            ContentValues done = new ContentValues();
            done.put(MediaStore.Images.Media.IS_PENDING, 0);
            getContentResolver().update(uri, done, null, null);
        }
        return uri;
    }

    private void applyConfig() {
        if (session == null) return;
        try {
            Config config = new Config(session);
            config.setPlaneFindingMode(Config.PlaneFindingMode.HORIZONTAL_AND_VERTICAL);
            config.setFocusMode(Config.FocusMode.AUTO);
            try {
                if (session.isDepthModeSupported(Config.DepthMode.AUTOMATIC)) {
                    config.setDepthMode(Config.DepthMode.AUTOMATIC);
                }
            } catch (Exception ignored) {
            }
            config.setFlashMode(flashOn ? Config.FlashMode.TORCH : Config.FlashMode.OFF);
            session.configure(config);
        } catch (Exception ignored) {
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            Toast.makeText(this, "カメラの許可が必要です", Toast.LENGTH_LONG).show();
            return;
        }
        try {
            if (session == null) {
                ArCoreApk.InstallStatus status = ArCoreApk.getInstance()
                        .requestInstall(this, !installRequested);
                if (status == ArCoreApk.InstallStatus.INSTALL_REQUESTED) {
                    installRequested = true;
                    return;
                }
                session = new Session(this);
                applyConfig();
            }
            applyConfig();
            session.resume();
            glView.onResume();
        } catch (Throwable e) {
            Toast.makeText(this, "ARを開始できません", Toast.LENGTH_LONG).show();
        }
    }

    @Override
    protected void onPause() {
        super.onPause();
        glView.onPause();
        if (session != null) session.pause();
    }

    private static class MultisampleConfigChooser
            implements GLSurfaceView.EGLConfigChooser {
        @Override
        public javax.microedition.khronos.egl.EGLConfig chooseConfig(
                javax.microedition.khronos.egl.EGL10 egl,
                javax.microedition.khronos.egl.EGLDisplay display) {
            int[] attribs = {
                    javax.microedition.khronos.egl.EGL10.EGL_RED_SIZE, 8,
                    javax.microedition.khronos.egl.EGL10.EGL_GREEN_SIZE, 8,
                    javax.microedition.khronos.egl.EGL10.EGL_BLUE_SIZE, 8,
                    javax.microedition.khronos.egl.EGL10.EGL_ALPHA_SIZE, 8,
                    javax.microedition.khronos.egl.EGL10.EGL_DEPTH_SIZE, 16,
                    javax.microedition.khronos.egl.EGL10.EGL_SAMPLE_BUFFERS, 1,
                    javax.microedition.khronos.egl.EGL10.EGL_SAMPLES, 4,
                    javax.microedition.khronos.egl.EGL10.EGL_RENDERABLE_TYPE, 4,
                    javax.microedition.khronos.egl.EGL10.EGL_NONE};
            javax.microedition.khronos.egl.EGLConfig[] configs =
                    new javax.microedition.khronos.egl.EGLConfig[1];
            int[] num = new int[1];
            if (egl.eglChooseConfig(display, attribs, configs, 1, num) && num[0] > 0) {
                return configs[0];
            }
            attribs[11] = 0;
            attribs[13] = 0;
            egl.eglChooseConfig(display, attribs, configs, 1, num);
            return configs[0];
        }
    }

    private class ReticleView extends View {
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        ReticleView(Context context) {
            super(context);
            paint.setColor(Color.WHITE);
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(3);
        }
        @Override
        protected void onDraw(Canvas canvas) {
            float cx = getWidth() / 2f;
            float cy = getHeight() / 2f;
            float r = 30 * getResources().getDisplayMetrics().density;
            paint.setColor(Color.argb(90, 0, 0, 0));
            paint.setStrokeWidth(5);
            canvas.drawCircle(cx, cy, r, paint);
            paint.setColor(reticleColor);
            paint.setStrokeWidth(3.5f);
            canvas.drawCircle(cx, cy, r, paint);
            paint.setStyle(Paint.Style.FILL);
            canvas.drawCircle(cx, cy, 4, paint);
            paint.setStyle(Paint.Style.STROKE);
        }
    }

    private class Renderer implements GLSurfaceView.Renderer {
        private final List<Anchor> anchors = new ArrayList<>();
        private final List<float[][]> anchorAxes = new ArrayList<>();
        volatile int pointCount = 0;
        volatile String summary = "";
        private int bgProgram;
        private int bgTexture;
        private int lineProgram;
        private int width;
        private int height;
        private float[] smoothedProv = null;
        private volatile boolean centerRequested = false;
        private volatile boolean undoRequested = false;
        volatile boolean finished = false;
        volatile int volumeStage = 0; // 0:底面 1:底面確定待ち 2:高さ調整 3:完了
        private final float[] proj = new float[16];
        private final float[] view = new float[16];

        void reset() {
            finished = false;
            volumeStage = 0;
            centerRequested = false;
            undoRequested = false;
            pointCount = 0;
            summary = "";
            glView.queueEvent(() -> {
                for (Anchor a : anchors) a.detach();
                anchors.clear();
                anchorAxes.clear();
                pointCount = 0;
                summary = "";
            });
        }

        void undo() {
            finished = false;
            if (volumeStage > 0) volumeStage--;
            undoRequested = true;
        }

        void finishMeasurement() {
            if ("volume".equals(mode) && volumeStage == 0 && pointCount >= 4) {
                volumeStage = 2;
                smoothedProv = null;
                return;
            }
            if ("volume".equals(mode) && volumeStage == 2) {
                centerRequested = true;
                return;
            }
            finished = true;
            smoothedProv = null;
        }

        void addCenter() {
            centerRequested = true;
        }

        private int maxPoints() {
            switch (mode) {
                case "line": case "height": case "circle": return 2;
                case "angle": case "rectangle": return 3;
                case "distance": return 1;
                case "volume": return 5;
                default: return Integer.MAX_VALUE;
            }
        }

        @Override
        public void onSurfaceCreated(GL10 gl, EGLConfig config) {
            GLES20.glClearColor(0, 0, 0, 1);
            int[] tex = new int[1];
            GLES20.glGenTextures(1, tex, 0);
            bgTexture = tex[0];
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, bgTexture);
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
                    GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR);
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
                    GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR);
            bgProgram = program(
                    "attribute vec4 aPos; attribute vec2 aUv; varying vec2 vUv;"
                            + "void main(){gl_Position=aPos; vUv=aUv;}",
                    "#extension GL_OES_EGL_image_external : require\n"
                            + "precision mediump float; varying vec2 vUv;"
                            + "uniform samplerExternalOES uTex;"
                            + "void main(){gl_FragColor=texture2D(uTex,vUv);}");
            lineProgram = program(
                    "attribute vec4 aPos; uniform mat4 uMvp;"
                            + "uniform float uPointSize; void main(){gl_Position=uMvp*aPos; gl_PointSize=uPointSize;}",
                    "precision mediump float; uniform vec4 uColor; uniform float uPoint;"
                            + "void main(){if(uPoint>0.5){vec2 d=gl_PointCoord-vec2(0.5);"
                            + "if(dot(d,d)>0.25) discard;} gl_FragColor=uColor;}");
        }

        @Override
        public void onSurfaceChanged(GL10 gl, int w, int h) {
            width = w;
            height = h;
            GLES20.glViewport(0, 0, w, h);
        }

        @Override
        public void onDrawFrame(GL10 gl) {
            GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT | GLES20.GL_DEPTH_BUFFER_BIT);
            if (session == null) return;
            session.setCameraTextureName(bgTexture);
            session.setDisplayGeometry(getWindowManager().getDefaultDisplay().getRotation(), width, height);
            Frame frame;
            try {
                frame = session.update();
            } catch (Exception e) {
                return;
            }
            drawBackground(frame);
            Camera camera = frame.getCamera();
            if (camera.getTrackingState() != TrackingState.TRACKING) {
                centerRequested = false;
                undoRequested = false;
                showLabels(new ArrayList<>());
                return;
            }
            camera.getProjectionMatrix(proj, 0, 0.1f, 100f);
            camera.getViewMatrix(view, 0);
            if (undoRequested) {
                undoRequested = false;
                smoothedProv = null;
                if (!anchors.isEmpty()) {
                    anchors.remove(anchors.size() - 1).detach();
                    anchorAxes.remove(anchorAxes.size() - 1);
                    pointCount = anchors.size();
                }
                    }
            if (centerRequested) {
                centerRequested = false;
                addPoint(frame);
            }
            float[] provisional = null;
            if (!finished && anchors.size() < maxPoints()
                    && !("volume".equals(mode) && volumeStage == 0 && anchors.size() >= 4)) {
                if (("volume".equals(mode) && volumeStage == 2)
                        || ("height".equals(mode) && anchors.size() == 1)) {
                    provisional = heightPoint(frame);
                } else {
                    HitResult hit = bestHit(frame, width / 2f, height / 2f);
                    if (hit != null) {
                        Pose p = hit.getHitPose();
                        provisional = onCenterRay(frame,
                                new float[]{p.tx(), p.ty(), p.tz()});
                    }
                }
            }
            if (provisional != null) {
                if (smoothedProv == null || dist(smoothedProv, provisional) > 0.3f) {
                    smoothedProv = provisional;
                } else {
                    float alpha = 1f;
                    smoothedProv = new float[]{
                            smoothedProv[0] + (provisional[0] - smoothedProv[0]) * alpha,
                            smoothedProv[1] + (provisional[1] - smoothedProv[1]) * alpha,
                            smoothedProv[2] + (provisional[2] - smoothedProv[2]) * alpha};
                }
                provisional = smoothedProv;
            } else {
                smoothedProv = null;
            }
            drawMeasurement(camera, provisional);
        }

        private float[] onCenterRay(Frame frame, float[] point) {
            float[] mvp = new float[16];
            Matrix.multiplyMM(mvp, 0, proj, 0, view, 0);
            float[] inv = new float[16];
            if (!Matrix.invertM(inv, 0, mvp, 0)) return point;
            float[] near = new float[4];
            float[] far = new float[4];
            Matrix.multiplyMV(near, 0, inv, 0, new float[]{0, 0, -1, 1}, 0);
            Matrix.multiplyMV(far, 0, inv, 0, new float[]{0, 0, 1, 1}, 0);
            float[] origin = {near[0] / near[3], near[1] / near[3], near[2] / near[3]};
            float[] dir = normalize(new float[]{
                    far[0] / far[3] - origin[0],
                    far[1] / far[3] - origin[1],
                    far[2] / far[3] - origin[2]});
            float t = dot(sub(point, origin), dir);
            if (t <= 0) return point;
            return add(origin, scale(dir, t));
        }

        private HitResult bestHit(Frame frame, float x, float y) {
            HitResult plane = null;
            HitResult fallback = null;
            for (HitResult hit : frame.hitTest(x, y)) {
                Object t = hit.getTrackable();
                if (plane == null && t instanceof Plane
                        && ((Plane) t).isPoseInPolygon(hit.getHitPose())) plane = hit;
                if (fallback == null && (t instanceof com.google.ar.core.DepthPoint
                        || (t instanceof Point && ((Point) t).getOrientationMode()
                        == Point.OrientationMode.ESTIMATED_SURFACE_NORMAL))) fallback = hit;
            }
            if (plane != null && fallback != null
                    && fallback.getDistance() < plane.getDistance() - 0.02f) {
                return fallback;
            }
            return plane != null ? plane : fallback;
        }

        private float[][] axesOf(Pose pose) {
            float[] origin = {pose.tx(), pose.ty(), pose.tz()};
            float[][] axes = new float[3][3];
            float[][] local = {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}};
            for (int i = 0; i < 3; i++) {
                float[] world = new float[3];
                pose.transformPoint(local[i], 0, world, 0);
                axes[i] = normalize(new float[]{
                        world[0] - origin[0], world[1] - origin[1], world[2] - origin[2]});
            }
            return axes;
        }

        private float[] heightPoint(Frame frame) {
            if (anchors.isEmpty()) return null;
            float[] base = pos(anchors.get(0));
            Pose cam = frame.getCamera().getPose();
            float[] z = cam.getZAxis();
            float fx = -z[0], fy = -z[1], fz = -z[2];
            float fh = (float) Math.sqrt(fx * fx + fz * fz);
            if (fh < 0.05f) return null;
            float dx = base[0] - cam.tx();
            float dz = base[2] - cam.tz();
            float horiz = (float) Math.sqrt(dx * dx + dz * dz);
            float y = cam.ty() + fy * (horiz / fh);
            float h = y - base[1];
            if (Math.abs(h) < 0.01f) h = h < 0 ? -0.01f : 0.01f;
            return new float[]{base[0], base[1] + h, base[2]};
        }

        private void addPoint(Frame frame) {
            if (("volume".equals(mode) && volumeStage == 2)
                    || ("height".equals(mode) && anchors.size() == 1)) {
                float[] point = heightPoint(frame);
                if (point == null) {
                    runOnUiThread(() -> Toast.makeText(MainActivity.this,
                            "真上・真下では測れません", Toast.LENGTH_SHORT).show());
                    return;
                }
                anchors.add(session.createAnchor(
                        new Pose(point, new float[]{0, 0, 0, 1})));
                anchorAxes.add(new float[][]{{1, 0, 0}, {0, 1, 0}, {0, 0, 1}});
                pointCount = anchors.size();
                if ("volume".equals(mode)) {
                    volumeStage = 3;
                    finished = true;
                }
                return;
            }
            HitResult hit = bestHit(frame, width / 2f, height / 2f);
            if (hit == null) {
                runOnUiThread(() -> Toast.makeText(MainActivity.this,
                        "まだ面を認識できていません", Toast.LENGTH_SHORT).show());
                return;
            }
            if (finished || anchors.size() >= maxPoints()) {
                for (Anchor a : anchors) a.detach();
                anchors.clear();
                anchorAxes.clear();
                pointCount = 0;
                summary = "";
                volumeStage = 0;
                finished = false;
                return;
            }
            Pose hitPose = hit.getHitPose();
            float[] hitPos = onCenterRay(frame,
                    new float[]{hitPose.tx(), hitPose.ty(), hitPose.tz()});
            anchors.add(hit.createAnchor());
            smoothedProv = null;
            anchorAxes.add(axesOf(hit.getHitPose()));
            pointCount = anchors.size();
            }

        private float[] pos(Anchor a) {
            Pose p = a.getPose();
            return new float[]{p.tx(), p.ty(), p.tz()};
        }

        private float[] sub(float[] a, float[] b) {
            return new float[]{a[0] - b[0], a[1] - b[1], a[2] - b[2]};
        }

        private float[] add(float[] a, float[] b) {
            return new float[]{a[0] + b[0], a[1] + b[1], a[2] + b[2]};
        }

        private float[] scale(float[] a, float s) {
            return new float[]{a[0] * s, a[1] * s, a[2] * s};
        }

        private float dot(float[] a, float[] b) {
            return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
        }

        private float length(float[] a) {
            return (float) Math.sqrt(dot(a, a));
        }

        private float[] normalize(float[] a) {
            float len = length(a);
            if (len < 1e-6f) return new float[]{1, 0, 0};
            return scale(a, 1f / len);
        }

        private float dist(float[] a, float[] b) {
            return length(sub(a, b));
        }

        private float[] mid(float[] a, float[] b) {
            return new float[]{(a[0] + b[0]) / 2, (a[1] + b[1]) / 2, (a[2] + b[2]) / 2};
        }

        private void drawBackground(Frame frame) {
            float[] quad = {-1, -1, 0, 1, -1, 0, -1, 1, 0, 1, 1, 0};
            FloatBuffer uvOut = buffer(new float[8]);
            frame.transformDisplayUvCoords(
                    buffer(new float[]{0, 1, 1, 1, 0, 0, 1, 0}), uvOut);
            float[] uv = new float[8];
            uvOut.position(0);
            uvOut.get(uv);
            GLES20.glDisable(GLES20.GL_DEPTH_TEST);
            GLES20.glUseProgram(bgProgram);
            int posLoc = GLES20.glGetAttribLocation(bgProgram, "aPos");
            int uvLoc = GLES20.glGetAttribLocation(bgProgram, "aUv");
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0);
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, bgTexture);
            GLES20.glUniform1i(GLES20.glGetUniformLocation(bgProgram, "uTex"), 0);
            GLES20.glEnableVertexAttribArray(posLoc);
            GLES20.glVertexAttribPointer(posLoc, 3, GLES20.GL_FLOAT, false, 0, buffer(quad));
            GLES20.glEnableVertexAttribArray(uvLoc);
            GLES20.glVertexAttribPointer(uvLoc, 2, GLES20.GL_FLOAT, false, 0, buffer(uv));
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4);
            GLES20.glDisableVertexAttribArray(posLoc);
            GLES20.glDisableVertexAttribArray(uvLoc);
        }

        private float[] project(float[] mvp, float[] point) {
            float[] clip = new float[4];
            Matrix.multiplyMV(clip, 0, mvp, 0,
                    new float[]{point[0], point[1], point[2], 1}, 0);
            if (clip[3] <= 0) return null;
            float nx = clip[0] / clip[3];
            float ny = clip[1] / clip[3];
            return new float[]{(nx + 1) / 2 * width, (1 - ny) / 2 * height};
        }

        private void addLabel(List<LabelItem> items, float[] mvp, String text,
                              float[] at, boolean blue) {
            float[] screen = project(mvp, at);
            if (screen != null) items.add(new LabelItem(text, screen[0], screen[1], blue));
        }

        private void segmentLabel(List<LabelItem> items, float[] mvp, float[] a, float[] b) {
            float[] sa = project(mvp, a);
            float[] sb = project(mvp, b);
            float[] screen = project(mvp, mid(a, b));
            if (screen == null) return;
            float x = screen[0];
            if (sa != null && sb != null
                    && Math.abs(sb[0] - sa[0]) < Math.abs(sb[1] - sa[1])) {
                x += width * 0.17f;
            }
            items.add(new LabelItem(fmt(dist(a, b)), x, screen[1], false));
        }


        private float[] cross(float[] a, float[] b) {
            return new float[]{a[1] * b[2] - a[2] * b[1],
                    a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]};
        }

        private float[][] planeAxes(float[] normal) {
            float[] up = {0, 1, 0};
            float[] u = cross(up, normal);
            if (length(u) < 0.1f) u = new float[]{1, 0, 0};
            u = normalize(u);
            float[] v = normalize(cross(normal, u));
            return new float[][]{u, v};
        }

        private void drawMeasurement(Camera camera, float[] provisional) {
            float[] mvp = new float[16];
            Matrix.multiplyMM(mvp, 0, proj, 0, view, 0);
            List<float[]> pts = new ArrayList<>();
            for (Anchor a : anchors) pts.add(pos(a));
            List<float[]> segments = new ArrayList<>();
            List<float[]> points = new ArrayList<>(pts);
            List<LabelItem> items = new ArrayList<>();
            String result = "";
            int n = pts.size();
            float[] prov = provisional;
            Pose camPose = camera.getPose();
            float[] camPos = {camPose.tx(), camPose.ty(), camPose.tz()};

            switch (mode) {
                case "line": {
                    float[] b = n >= 2 ? pts.get(1) : prov;
                    if (n >= 1 && b != null) {
                        segments.add(pts.get(0)); segments.add(b);
                        segmentLabel(items, mvp, pts.get(0), b);
                        result = "ライン: " + fmt(dist(pts.get(0), b));
                    }
                    break;
                }
                case "height": {
                    float[] b = n >= 2 ? pts.get(1) : prov;
                    if (n >= 1 && b != null) {
                        float[] top = {pts.get(0)[0], b[1], pts.get(0)[2]};
                        segments.add(pts.get(0)); segments.add(top);
                        float h = Math.abs(b[1] - pts.get(0)[1]);
                        segmentLabel(items, mvp, pts.get(0), top);
                        result = "高さ: " + fmt(h);
                    }
                    break;
                }
                case "angle": {
                    float[] c = n >= 3 ? pts.get(2) : (n == 2 ? prov : null);
                    if (n >= 2) {
                        segments.add(pts.get(1)); segments.add(pts.get(0));
                        segmentLabel(items, mvp, pts.get(1), pts.get(0));
                    } else if (n == 1 && prov != null) {
                        segments.add(pts.get(0)); segments.add(prov);
                    }
                    if (n >= 2 && c != null) {
                        segments.add(pts.get(1)); segments.add(c);
                        segmentLabel(items, mvp, pts.get(1), c);
                        float[] v1 = sub(pts.get(0), pts.get(1));
                        float[] v2 = sub(c, pts.get(1));
                        if (length(v1) < 0.02f || length(v2) < 0.02f) break;
                        double cos = dot(v1, v2) / Math.max(1e-6, length(v1) * length(v2));
                        double deg = Math.toDegrees(Math.acos(Math.max(-1, Math.min(1, cos))));
                        String text = String.format(Locale.JAPAN, "%.2f°", deg);
                        addLabel(items, mvp, text, pts.get(1), true);
                        result = "角度: " + text;
                    }
                    break;
                }
                case "distance": {
                    float[] p = n >= 1 ? pts.get(0) : prov;
                    if (p != null) {
                        float d = dist(camPos, p);
                        addLabel(items, mvp, fmt(d), p, false);
                        result = "距離: " + fmt(d);
                    }
                    break;
                }
                case "polyline": {
                    List<float[]> all = new ArrayList<>(pts);
                    if (prov != null && n >= 1) all.add(prov);
                    float total = 0;
                    for (int i = 1; i < all.size(); i++) {
                        segments.add(all.get(i - 1)); segments.add(all.get(i));
                        segmentLabel(items, mvp, all.get(i - 1), all.get(i));
                        total += dist(all.get(i - 1), all.get(i));
                    }
                    if (all.size() >= 2) {
                        addLabel(items, mvp, "P = " + fmt(total), all.get(all.size() - 1), true);
                    }
                    if (pts.size() >= 2) {
                        float placed = 0;
                        for (int i = 1; i < pts.size(); i++) placed += dist(pts.get(i - 1), pts.get(i));
                        result = "ポリライン: P = " + fmt(placed);
                    }
                    break;
                }
                case "rectangle": {
                    if (n == 1 && prov != null) {
                        segments.add(pts.get(0)); segments.add(prov);
                        segmentLabel(items, mvp, pts.get(0), prov);
                    }
                    if (n >= 2) {
                        float[] a = pts.get(0);
                        float[] uVec = sub(pts.get(1), a);
                        float w = length(uVec);
                        float[] u = normalize(uVec);
                        float[] normal = anchorAxes.get(0)[1];
                        float[] v = normalize(cross(normal, u));
                        float[] c = n >= 3 ? pts.get(2) : prov;
                        float dv = c != null ? dot(sub(c, a), v) : 0;
                        float[] c1 = a;
                        float[] c2 = add(a, scale(u, w));
                        float[] c3 = add(c2, scale(v, dv));
                        float[] c4 = add(a, scale(v, dv));
                        float[][] corners = {c1, c2, c3, c4};
                        for (int i = 0; i < 4; i++) {
                            segments.add(corners[i]);
                            segments.add(corners[(i + 1) % 4]);
                            segmentLabel(items, mvp, corners[i], corners[(i + 1) % 4]);
                        }
                        float h = Math.abs(dv);
                        float perimeter = 2 * (w + h);
                        double area = (double) w * h;
                        addLabel(items, mvp,
                                "P = " + fmt(perimeter) + "  S = " + fmtArea(area), c3, true);
                        result = "長方形: " + fmt(w) + " \u00d7 " + fmt(h)
                                + " / P = " + fmt(perimeter) + " / S = " + fmtArea(area);
                    }
                    break;
                }
                case "circle": {
                    float[] b = n >= 2 ? pts.get(1) : prov;
                    if (n >= 1 && b != null) {
                        float[] center = pts.get(0);
                        float[] normal = anchorAxes.get(0)[1];
                        float[][] axes = planeAxes(normal);
                        float[] u = axes[0];
                        float[] v = axes[1];
                        float[] d = sub(b, center);
                        float[] flat = sub(d, scale(normal, dot(d, normal)));
                        float r = length(flat);
                        float[] prev = null;
                        float[] first = null;
                        for (int i = 0; i <= 48; i++) {
                            double theta = i * Math.PI * 2 / 48;
                            float[] p = add(center, add(scale(u, (float) (r * Math.cos(theta))),
                                    scale(v, (float) (r * Math.sin(theta)))));
                            if (prev != null) {
                                segments.add(prev);
                                segments.add(p);
                            } else {
                                first = p;
                            }
                            prev = p;
                        }
                        float[] edge = add(center, flat);
                        segments.add(center); segments.add(edge);
                        addLabel(items, mvp, "R = " + fmt(r), mid(center, edge), false);
                        double perimeter = 2 * Math.PI * r;
                        double area = Math.PI * r * r;
                        addLabel(items, mvp,
                                "P = " + fmt((float) perimeter) + "  S = " + fmtArea(area),
                                first != null ? first : center, true);
                        result = "円: R = " + fmt(r)
                                + " / P = " + fmt((float) perimeter)
                                + " / S = " + fmtArea(area);
                    }
                    break;
                }
                case "area": {
                    List<float[]> all = new ArrayList<>(pts);
                    if (prov != null && n >= 2) all.add(prov);
                    if (all.size() >= 2) {
                        float perimeter = 0;
                        for (int i = 0; i < all.size(); i++) {
                            float[] a = all.get(i);
                            float[] b = all.get((i + 1) % all.size());
                            if (all.size() == 2 && i == 1) break;
                            segments.add(a); segments.add(b);
                            segmentLabel(items, mvp, a, b);
                            perimeter += dist(a, b);
                        }
                        if (all.size() >= 3) {
                            double cx = 0, cy = 0, cz = 0;
                            float[] centroid = {0, 0, 0};
                            for (int i = 0; i < all.size(); i++) {
                                float[] p = all.get(i);
                                float[] q = all.get((i + 1) % all.size());
                                cx += (p[1] - q[1]) * (p[2] + q[2]);
                                cy += (p[2] - q[2]) * (p[0] + q[0]);
                                cz += (p[0] - q[0]) * (p[1] + q[1]);
                                centroid = add(centroid, p);
                            }
                            double area = 0.5 * Math.sqrt(cx * cx + cy * cy + cz * cz);
                            centroid = scale(centroid, 1f / all.size());
                            addLabel(items, mvp,
                                    "P = " + fmt(perimeter) + "  S = " + fmtArea(area),
                                    centroid, true);
                            if (prov == null || n < 2) {
                                result = "面積: P = " + fmt(perimeter) + " / S = " + fmtArea(area);
                            } else if (pts.size() >= 3) {
                                float pp = 0;
                                double pcx = 0, pcy = 0, pcz = 0;
                                for (int i = 0; i < pts.size(); i++) {
                                    float[] a2 = pts.get(i);
                                    float[] b2 = pts.get((i + 1) % pts.size());
                                    pp += dist(a2, b2);
                                    pcx += (a2[1] - b2[1]) * (a2[2] + b2[2]);
                                    pcy += (a2[2] - b2[2]) * (a2[0] + b2[0]);
                                    pcz += (a2[0] - b2[0]) * (a2[1] + b2[1]);
                                }
                                double parea = 0.5 * Math.sqrt(pcx * pcx + pcy * pcy + pcz * pcz);
                                result = "面積: P = " + fmt(pp) + " / S = " + fmtArea(parea);
                            }
                        }
                    }
                    break;
                }
                case "volume": {
                    float[] dPoint = n >= 5 ? pts.get(4) : (volumeStage == 2 ? prov : null);
                    List<float[]> basePts = new ArrayList<>();
                    for (int i = 0; i < Math.min(n, 4); i++) basePts.add(pts.get(i));
                    if (basePts.size() < 4 && prov != null && volumeStage == 0) {
                        basePts.add(prov);
                    }
                    for (int i = 0; i + 1 < basePts.size(); i++) {
                        segments.add(basePts.get(i));
                        segments.add(basePts.get(i + 1));
                        segmentLabel(items, mvp, basePts.get(i), basePts.get(i + 1));
                    }
                    if (basePts.size() == 4) {
                        segments.add(basePts.get(3));
                        segments.add(basePts.get(0));
                        segmentLabel(items, mvp, basePts.get(3), basePts.get(0));
                        float h = dPoint != null ? Math.abs(dPoint[1] - basePts.get(0)[1]) : 0;
                        float upSign = dPoint != null && dPoint[1] < basePts.get(0)[1] ? -1 : 1;
                        if (h > 0) {
                            float[][] top = new float[4][];
                            for (int i = 0; i < 4; i++) {
                                top[i] = add(basePts.get(i), new float[]{0, upSign * h, 0});
                            }
                            for (int i = 0; i < 4; i++) {
                                segments.add(top[i]);
                                segments.add(top[(i + 1) % 4]);
                                segments.add(basePts.get(i));
                                segments.add(top[i]);
                            }
                            segmentLabel(items, mvp, basePts.get(0), top[0]);
                            float[] crossSum = {0, 0, 0};
                            double perimeter = 0;
                            for (int i = 0; i < 4; i++) {
                                float[] a = basePts.get(i);
                                float[] b = basePts.get((i + 1) % 4);
                                crossSum = add(crossSum, cross(a, b));
                                perimeter += dist(a, b);
                            }
                            double baseArea = length(crossSum) / 2.0;
                            double volume = baseArea * h;
                            double surface = 2 * baseArea + perimeter * h;
                            addLabel(items, mvp,
                                    "S = " + fmtArea(surface) + "  V = " + fmtVolume(volume),
                                    top[2], true);
                            result = "体積: 高さ " + fmt(h)
                                    + " / S = " + fmtArea(surface)
                                    + " / V = " + fmtVolume(volume);
                        }
                    }
                    break;
                }
                default:
                    break;
            }
            summary = result;
            showLabels(items);

            GLES20.glUseProgram(lineProgram);
            int posLoc = GLES20.glGetAttribLocation(lineProgram, "aPos");
            int mvpLoc = GLES20.glGetUniformLocation(lineProgram, "uMvp");
            int colorLoc = GLES20.glGetUniformLocation(lineProgram, "uColor");
            int pointLoc = GLES20.glGetUniformLocation(lineProgram, "uPoint");
            GLES20.glUniform1f(pointLoc, 0f);
            GLES20.glUniform1f(GLES20.glGetUniformLocation(lineProgram, "uPointSize"),
                    pointSize * getResources().getDisplayMetrics().density);
            GLES20.glUniformMatrix4fv(mvpLoc, 1, false, mvp, 0);
            GLES20.glEnableVertexAttribArray(posLoc);
            GLES20.glEnable(GLES20.GL_BLEND);
            GLES20.glBlendFunc(GLES20.GL_SRC_ALPHA, GLES20.GL_ONE_MINUS_SRC_ALPHA);
            float cr = Color.red(lineColor) / 255f;
            float cg = Color.green(lineColor) / 255f;
            float cb = Color.blue(lineColor) / 255f;
            if (!segments.isEmpty()) {
                float[] data = new float[segments.size() * 3];
                for (int i = 0; i < segments.size(); i++) {
                    System.arraycopy(segments.get(i), 0, data, i * 3, 3);
                }
                GLES20.glVertexAttribPointer(posLoc, 3, GLES20.GL_FLOAT, false, 0, buffer(data));
                GLES20.glLineWidth(lineWidth + 3);
                GLES20.glUniform4f(colorLoc, cr, cg, cb, 0.25f);
                GLES20.glDrawArrays(GLES20.GL_LINES, 0, segments.size());
                GLES20.glLineWidth(lineWidth);
                GLES20.glUniform4f(colorLoc, cr, cg, cb, 1f);
                GLES20.glDrawArrays(GLES20.GL_LINES, 0, segments.size());
            }
            if (!points.isEmpty()) {
                float[] data = new float[points.size() * 3];
                for (int i = 0; i < points.size(); i++) {
                    System.arraycopy(points.get(i), 0, data, i * 3, 3);
                }
                GLES20.glVertexAttribPointer(posLoc, 3, GLES20.GL_FLOAT, false, 0, buffer(data));
                GLES20.glUniform4f(colorLoc, cr, cg, cb, 1f);
                GLES20.glUniform1f(pointLoc, 1f);
                GLES20.glDrawArrays(GLES20.GL_POINTS, 0, points.size());
            }
            GLES20.glDisableVertexAttribArray(posLoc);
        }

        private FloatBuffer buffer(float[] data) {
            ByteBuffer bb = ByteBuffer.allocateDirect(data.length * 4);
            bb.order(ByteOrder.nativeOrder());
            FloatBuffer fb = bb.asFloatBuffer();
            fb.put(data);
            fb.position(0);
            return fb;
        }

        private int program(String vertex, String fragment) {
            int vs = shader(GLES20.GL_VERTEX_SHADER, vertex);
            int fs = shader(GLES20.GL_FRAGMENT_SHADER, fragment);
            int p = GLES20.glCreateProgram();
            GLES20.glAttachShader(p, vs);
            GLES20.glAttachShader(p, fs);
            GLES20.glLinkProgram(p);
            return p;
        }

        private int shader(int type, String code) {
            int s = GLES20.glCreateShader(type);
            GLES20.glShaderSource(s, code);
            GLES20.glCompileShader(s);
            return s;
        }
    }
}
EOF_2
cat > src/com/workbenchnote/arruler/ArchiveActivity.java <<'EOF_3'
package com.workbenchnote.arruler;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Bundle;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

public class ArchiveActivity extends Activity {
    private static final int NAVY = Color.rgb(20, 33, 61);
    private static final int CREAM = Color.rgb(255, 246, 236);
    private static final int ORANGE = Color.rgb(232, 72, 12);
    private static final int GRAY = Color.rgb(120, 125, 135);

    private int dp(float v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    private GradientDrawable shape(int color, float radiusDp) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(color);
        d.setCornerRadius(dp(radiusDp));
        return d;
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        showList();
    }

    private void showList() {
        SharedPreferences prefs = getSharedPreferences("archive", Context.MODE_PRIVATE);
        String raw = prefs.getString("items", "");
        List<String> entries = new ArrayList<>();
        if (!raw.isEmpty()) {
            for (String item : raw.split("\n")) entries.add(item);
        }
        Collections.reverse(entries);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(Color.WHITE);
        root.setPadding(dp(16), dp(16), dp(16), dp(16));

        TextView header = new TextView(this);
        header.setText("保存した測定");
        header.setTextSize(22);
        header.setTypeface(Typeface.DEFAULT_BOLD);
        header.setTextColor(NAVY);
        root.addView(header);

        TextView hint = new TextView(this);
        hint.setText("タップで写真、長押しで削除");
        hint.setTextSize(13);
        hint.setTextColor(GRAY);
        hint.setPadding(0, dp(4), 0, dp(12));
        root.addView(hint);

        if (entries.isEmpty()) {
            TextView empty = new TextView(this);
            empty.setText("まだ保存がありません。\n測ったあと「保存」を押してください。");
            empty.setTextSize(15);
            empty.setTextColor(Color.DKGRAY);
            root.addView(empty);
            setContentView(root);
            return;
        }

        ScrollView scroll = new ScrollView(this);
        LinearLayout list = new LinearLayout(this);
        list.setOrientation(LinearLayout.VERTICAL);
        scroll.addView(list);
        root.addView(scroll, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f));

        for (String entry : entries) {
            list.addView(card(entry, prefs, entries));
        }
        setContentView(root);
    }

    private View card(String entry, SharedPreferences prefs, List<String> entries) {
        int tab = entry.indexOf('\t');
        String text = tab >= 0 ? entry.substring(0, tab) : entry;
        String uriText = tab >= 0 ? entry.substring(tab + 1) : null;

        String date = "";
        String summary = text;
        if (text.length() > 18 && text.charAt(4) == '/' && text.charAt(7) == '/') {
            date = text.substring(5, 16);
            summary = text.substring(18).trim();
        }
        String mode = "";
        String value = summary;
        int colon = summary.indexOf(": ");
        if (colon > 0 && colon <= 6) {
            mode = summary.substring(0, colon);
            value = summary.substring(colon + 2);
        }

        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackground(shape(CREAM, 14));
        card.setPadding(dp(14), dp(10), dp(14), dp(10));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.setMargins(0, 0, 0, dp(10));
        card.setLayoutParams(lp);

        LinearLayout top = new LinearLayout(this);
        top.setOrientation(LinearLayout.HORIZONTAL);
        top.setGravity(Gravity.CENTER_VERTICAL);
        if (!mode.isEmpty()) {
            TextView badge = new TextView(this);
            badge.setText(mode);
            badge.setTextSize(13);
            badge.setTypeface(Typeface.DEFAULT_BOLD);
            badge.setTextColor(Color.WHITE);
            badge.setGravity(Gravity.CENTER);
            badge.setBackground(shape(ORANGE, 14));
            badge.setPadding(dp(12), dp(3), dp(12), dp(3));
            top.addView(badge);
        }
        TextView dateView = new TextView(this);
        dateView.setText(date);
        dateView.setTextSize(13);
        dateView.setTextColor(GRAY);
        dateView.setGravity(Gravity.END);
        top.addView(dateView, new LinearLayout.LayoutParams(0,
                LinearLayout.LayoutParams.WRAP_CONTENT, 1f));
        card.addView(top);

        TextView valueView = new TextView(this);
        valueView.setText(value);
        valueView.setTextSize(18);
        valueView.setTypeface(Typeface.DEFAULT_BOLD);
        valueView.setTextColor(NAVY);
        valueView.setPadding(0, dp(6), 0, 0);
        card.addView(valueView);

        card.setOnClickListener(v -> {
            if (uriText != null) showPhoto(text, Uri.parse(uriText));
        });
        card.setOnLongClickListener(v -> {
            new android.app.AlertDialog.Builder(this)
                    .setMessage("削除しますか？")
                    .setPositiveButton("削除", (dialog, which) -> {
                        if (uriText != null) {
                            try {
                                getContentResolver().delete(Uri.parse(uriText), null, null);
                            } catch (Exception ignored) {
                            }
                        }
                        List<String> rest = new ArrayList<>(entries);
                        rest.remove(entry);
                        Collections.reverse(rest);
                        prefs.edit().putString("items", String.join("\n", rest)).apply();
                        showList();
                    })
                    .setNegativeButton("キャンセル", null)
                    .show();
            return true;
        });
        return card;
    }

    private void showPhoto(String text, Uri uri) {
        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);

        ImageView image = new ImageView(this);
        image.setImageURI(uri);
        image.setScaleType(ImageView.ScaleType.FIT_CENTER);
        root.addView(image, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT));

        Button back = new Button(this);
        back.setText("戻る");
        back.setTextColor(NAVY);
        back.setTextSize(15);
        back.setAllCaps(false);
        back.setBackground(shape(CREAM, 26));
        back.setOnClickListener(v -> showList());
        FrameLayout.LayoutParams backLp = new FrameLayout.LayoutParams(dp(84), dp(48));
        backLp.gravity = Gravity.TOP | Gravity.START;
        backLp.setMargins(dp(16), dp(24), 0, 0);
        root.addView(back, backLp);

        Button share = new Button(this);
        share.setText("共有");
        share.setTextColor(Color.WHITE);
        share.setTextSize(15);
        share.setAllCaps(false);
        share.setBackground(shape(ORANGE, 26));
        share.setOnClickListener(v -> {
            Intent intent = new Intent(Intent.ACTION_SEND);
            intent.setType("image/jpeg");
            intent.putExtra(Intent.EXTRA_STREAM, uri);
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            intent.putExtra(Intent.EXTRA_TEXT, text);
            startActivity(Intent.createChooser(intent, "共有"));
        });
        FrameLayout.LayoutParams shareLp = new FrameLayout.LayoutParams(dp(84), dp(48));
        shareLp.gravity = Gravity.TOP | Gravity.END;
        shareLp.setMargins(0, dp(24), dp(16), 0);
        root.addView(share, shareLp);

        setContentView(root);
    }
}
EOF_3
python3 -c 'import base64,pathlib; data="""iVBORw0KGgoAAAANSUhEUgAAAgAAAAIACAIAAAB7GkOtAAAKI0lEQVR4nO3dwXEUWRZAUTGBCWAA
velNb8YAjSdYhyeNAb3pzWzGATnRC0UQxABSqSorM9+/52yBiiR5/9/8Kol69+HT4wMAPf86+gIA
OIYAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBA
lAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECU
AABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQA
AEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAA
RAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABE
CQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJ
AECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkA
QJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBA
lAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECU
AABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQA
AEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQNT7oy9gD09fvr7p93/8/Ljh
q93O9bzM9bzM9bzs5etZ27IB2H+MgPV820mW7MSCAbD1A5t73lgWy8BSAbD1A3e1WAbWeRPY7g/s
Y5ndZoUTwDL/GMAUaxwFxp8A7P7AUabvP7MDMP3uA9ON3oUGB2D0fQeWMXcvmhqAuXccWM/QHWlq
AAC40cgADI0tsLCJ+9K8AEy8y0DBuN1pXgAA2MSwAIwLLJAya48aFgAAtjIpALPSCjQN2qkmBQCA
DQkAQJQAAESNCcCgL6sBcVP2qzEBAGBbAgAQJQAAUQIAECUAAFECABAlAABRAgAQJQAAUQIAECUA
AFECABAlAABRAgAQJQAAUQIAECUAAFECABAlAABRAgAQJQAAUQIAECUAAFECABD1/ugL4HVPX74e
fQmn5v68zP15Wfn+OAEARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAA
RAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAES9+/Dp8ehr
uMjTl69HXwLApT5+HrC1OgEARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBA
lAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECU
AABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQA
AEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAA
RAkAQJQAAEQJAECUAABECQBAlAAARI0JwMfPj0dfAsBFpuxXYwIAwLYEACBKAACiJgVgypfVgLJB
O9WkAACwoWEBGJRWIGjWHjUsAABsZV4AZgUW6Bi3O80LwMPAuwwsb+K+NDIAANxuagAmxhZY1dAd
aWoAHsbecWAxc/eiwQF4mHzfgTWM3oVmB+Bh+N0HRpu+/7z78Gn2X+Cbpy9fj74EoGL61v9s/Ang
mzX+PYDzW2a3WecE8I2jAHAny2z9zxYMwDMZADa02Nb/bNkAfE8MgCssuel/LxEAAH60zpvAALyJ
AABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQA
AEQJAECUAABECQBAlAAARAkAQJQAAEQJAECUAABECQBAlAAARAkAQJQAAES9P/oCeN3T//781S99
/O0/e14J/Mh8zvXuw6fHo6+Bn3hhUf2KxcZuzOcaBOB0rlha37PMuCvzuRIBOJEbl9b3LDM2Zz7X
403gs9hwdW3+amA+l+QEcLy7LgaPWtzIfC7MCeBg934U8qjFLczn2gTgSPtMvzXGdczn8gTgMHvO
vTXGW5nPAgE4xv4Tb41xOfMZ4SeBZ/jpe2XWDCdhPofyXUAHuHxhXPg9Epu/IGXms0MA9nbhYrhi
JdzvlekwnyneAzij69aAlcM+zOcyBGBXlzwE3bJOLvmzvjLLr5jPGgE4l9ufkjxncT/mczECsJ9X
H222Whuvvo6HLH5kPoMEACBKAM5i26OxgzbbMp9LEgCAKD8HsJOtvsD69+9/bXE5cC9//Pffl/y2
3d5y4AVOAKdg1qkx82cgAABRAgAQJQAAUQIAECUAAFECABAlAKfgPz+hxsyfgQDsxHc9w+Wsl334
TOBhLvwxy4fXnrAsMP6PgQlyAjiLbU/Eztdsy3wuSQAAogRgP7t9Dob/ZosrmM8gATiX29eYwzX3
Yz4XIwC7uveHYt/7Q71Zm/msEYAzum6NebZiH+ZzGT4Q5gCXr4QLn4Y2f0HKzGeHABzjrU9DP10Y
m7wI/Mh8RvhBsBkcnzkz8zmU9wCOsf/DjscrLmc+IwTgMHtOvNXFW5nPAgE40j5zb3VxHfO5PAE4
2L2n3+riFuZzbb4L6Cw2fxvN0mJD5nNJTgBnse16sLrYlvlckhPA6dz4qGVpcVfmcyUCcFJXLDNL
i92YzzUIwAAvLDaLisOZz7kEACDKm8AAUQIAECUAAFECABAlAABRAgAQJQAAUQIAECUAAFECABAl
AABRAgAQJQAAUQIAECUAAFECABAlAABRAgAQJQAAUQIAECUAAFECABAlAABRAgAQJQAAUQIAECUA
AFECABAlAABRAgAQJQAAUQIAECUAAFECABAlAABRAgAQJQAAUQIAECUAAFECABAlAABRAgAQJQAA
UQIAECUAAFECABAlAABRAgAQJQAAUQIAECUAAFECABAlAABRAgAQJQAAUQIAECUAAFECABAlAABR
AgAQJQAAUQIAECUAAFECABAlAABRAgAQJQAAUQIAECUAAFECABAlAABRAgAQJQAAUQIAECUAAFEC
ABAlAABRAgAQJQAAUQIAECUAAFECABAlAABRAgAQJQAAUQIAECUAAFECABAlAABRAgAQJQAAUQIA
ECUAAFECABD1D3JGpyc5qe0iAAAAAElFTkSuQmCC"""; pathlib.Path("res/mipmap/icon.png").write_bytes(base64.b64decode(data))'

echo "== android.jar を探す =="
AJ=""
for f in "$HOME/parking-app/android.jar" "$PREFIX/share/aapt/android.jar" "$D/android.jar"; do
    if [ -f "$f" ]; then AJ="$f"; break; fi
done
if [ -z "$AJ" ]; then
    echo "android.jar を取得中"
    python3 -c 'import urllib.request; urllib.request.urlretrieve("https://github.com/Reginer/aosp-android-jar/raw/main/android-34/android.jar", "android.jar")'
    AJ="$D/android.jar"
fi
echo "使用: $AJ"

echo "== ARCore を取得 =="
python3 -c '
import urllib.request, hashlib, zipfile, pathlib
url = "https://dl.google.com/dl/android/maven2/com/google/ar/core/1.46.0/core-1.46.0.aar"
data = urllib.request.urlopen(url).read()
h = hashlib.sha256(data).hexdigest()
print(h)
assert h == "c4eac78a54a3b23aa03e87a8c0ac5c69027df735b155316cbfd72fe2f5c899ea", "ARCore SHA mismatch"
pathlib.Path("arcore.aar").write_bytes(data)
z = zipfile.ZipFile("arcore.aar")
pathlib.Path("arcore-classes.jar").write_bytes(z.read("classes.jar"))
for name in ["jni/arm64-v8a/libarcore_sdk_c.so", "jni/arm64-v8a/libarcore_sdk_jni.so"]:
    out = pathlib.Path("lib/arm64-v8a") / pathlib.Path(name).name
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(z.read(name))
print("ARCORE_OK")
'

echo "== ビルド =="
rm -rf gen obj dexout res.zip base.apk aligned.apk
mkdir gen obj dexout
aapt2 compile --no-crunch --dir res -o res.zip
aapt2 link -o base.apk -I "$AJ" --manifest AndroidManifest.xml res.zip --java gen --min-sdk-version 24 --target-sdk-version 34 --version-code 84 --version-name 1.6
javac -encoding UTF-8 -source 8 -target 8 -cp "$AJ:arcore-classes.jar" -d obj $(find src gen -name '*.java')
d8 --release --min-api 24 --lib "$AJ" --output dexout $(find obj -name '*.class') arcore-classes.jar
zip -qj base.apk dexout/classes.dex
zip -qr base.apk lib
if command -v zipalign >/dev/null 2>&1; then
    zipalign -f 4 base.apk aligned.apk
else
    cp base.apk aligned.apk
fi

echo "== 署名 =="
if [ ! -f key.jks ]; then
    keytool -genkeypair -keystore key.jks -alias k -keyalg RSA -keysize 2048 -validity 10000 -storepass arruler -keypass arruler -dname "CN=ar-ruler"
fi
apksigner sign --ks key.jks --ks-pass pass:arruler --key-pass pass:arruler --out camera-ruler.apk aligned.apk
cp camera-ruler.apk /sdcard/Download/camera-ruler.apk 2>/dev/null || true
echo "BUILD_OK"
aapt2 dump badging camera-ruler.apk | head -n 4
ls -l camera-ruler.apk
sha256sum camera-ruler.apk
echo "完成: Download/camera-ruler.apk をファイルアプリでタップしてインストールしてください"
