package space.mooncellar.rooftops;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Environment;
import android.provider.DocumentsContract;
import android.provider.MediaStore;
import android.provider.OpenableColumns;
import android.util.DisplayMetrics;
import android.view.Display;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.View;
import android.view.WindowInsets;

import org.libsdl.app.SDLActivity;
import org.libsdl.app.SDLSurface;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.io.Writer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

public class GameActivity extends SDLActivity {
    private static final int PICK_GAME = 4801;
    private static final int PICK_TEXTURE_FOLDER = 4802;

    private static volatile String sPicked;
    private static volatile String sPickDir;

    private static volatile String sFolderPicked;

    private static volatile int[] sInsets = {0, 0, 0, 0};

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        final View decor = getWindow().getDecorView();
        decor.setOnApplyWindowInsetsListener((v, insets) -> {
            sInsets = readInsets(insets);
            return v.onApplyWindowInsets(insets);
        });
    }

    @Override
    protected void onResume() {
        super.onResume();
        View decor = getWindow().getDecorView();
        decor.requestApplyInsets();
        sInsets = readInsets(decor.getRootWindowInsets());
    }

    public static int[] windowInsets() {
        int[] insets = sInsets;
        return new int[] {insets[0], insets[1], insets[2], insets[3]};
    }

    public static float displayDensity() {
        SDLActivity activity = mSingleton;
        return activity == null ? 1.0f : activity.getResources().getDisplayMetrics().density;
    }

    private static int[] readInsets(WindowInsets insets) {
        int[] out = {0, 0, 0, 0};
        if (insets == null) return out;
        if (Build.VERSION.SDK_INT >= 30) {
            android.graphics.Insets bars = insets.getInsets(WindowInsets.Type.systemBars()
                    | WindowInsets.Type.displayCutout() | WindowInsets.Type.systemGestures()
                    | WindowInsets.Type.mandatorySystemGestures());
            out[0] = bars.left;
            out[1] = bars.top;
            out[2] = bars.right;
            out[3] = bars.bottom;
        } else {
            out[0] = insets.getSystemWindowInsetLeft();
            out[1] = insets.getSystemWindowInsetTop();
            out[2] = insets.getSystemWindowInsetRight();
            out[3] = insets.getSystemWindowInsetBottom();
            if (Build.VERSION.SDK_INT >= 28 && insets.getDisplayCutout() != null) {
                android.view.DisplayCutout cut = insets.getDisplayCutout();
                out[0] = Math.max(out[0], cut.getSafeInsetLeft());
                out[1] = Math.max(out[1], cut.getSafeInsetTop());
                out[2] = Math.max(out[2], cut.getSafeInsetRight());
                out[3] = Math.max(out[3], cut.getSafeInsetBottom());
            }
        }
        return out;
    }

    @Override
    protected String[] getLibraries() {
        return new String[] {"SDL2", "main"};
    }

    private static volatile boolean sTurned;

    private static volatile float sFrameRate;
    private static volatile SurfaceHolder sSurfaceHolder;

    @Override
    public void setOrientationBis(int w, int h, boolean resizable, String hint) {
        setRequestedOrientation(sTurned ? ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                                        : ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE);
    }

    @Override
    protected SDLSurface createSDLSurface(Context context) {
        return new SDLSurface(context) {
            @Override
            public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {
                checkLetterbox(width, height);
                sSurfaceHolder = holder;
                super.surfaceChanged(holder, format, width, height);
                applyFrameRate(holder.getSurface());
            }

            @Override
            public void surfaceDestroyed(SurfaceHolder holder) {
                sSurfaceHolder = null;
                nativeSurfaceDestroying();
                super.surfaceDestroyed(holder);
            }
        };
    }

    public static void setFrameRate(float fps) {
        sFrameRate = fps > 0 ? fps : 0f;
        SDLActivity activity = mSingleton;
        if (activity == null) return;
        activity.runOnUiThread(() -> {
            SurfaceHolder holder = sSurfaceHolder;
            if (holder != null) applyFrameRate(holder.getSurface());
        });
    }

    private static void applyFrameRate(Surface surface) {
        if (surface == null || !surface.isValid()) return;
        float fps = sFrameRate;
        if (Build.VERSION.SDK_INT >= 31) {
            surface.setFrameRate(
                    fps,
                    fps > 0 ? Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE
                            : Surface.FRAME_RATE_COMPATIBILITY_DEFAULT,
                    Surface.CHANGE_FRAME_RATE_ONLY_IF_SEAMLESS);
        } else if (Build.VERSION.SDK_INT >= 30) {
            surface.setFrameRate(
                    fps,
                    fps > 0 ? Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE
                            : Surface.FRAME_RATE_COMPATIBILITY_DEFAULT);
        }
    }

    private static native void nativeSurfaceDestroying();

    private void checkLetterbox(int width, int height) {
        if (sTurned || isInMultiWindowMode()) return;
        DisplayMetrics real = new DisplayMetrics();
        getWindowManager().getDefaultDisplay().getRealMetrics(real);
        boolean portraitScreen = real.heightPixels > real.widthPixels;
        boolean band = width > height && (width < real.widthPixels || height < real.heightPixels);
        if (portraitScreen && band) {
            sTurned = true;
            setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED);
        }
    }

    public static void pickFile(String dir, String mime) {
        sPicked = "";
        sPickDir = dir;
        final SDLActivity activity = mSingleton;
        if (activity == null) {
            sPicked = "-";
            return;
        }
        activity.runOnUiThread(() -> {
            Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
            intent.addCategory(Intent.CATEGORY_OPENABLE);
            intent.setType(mime);
            try {
                activity.startActivityForResult(intent, PICK_GAME);
            } catch (Exception e) {
                sPicked = "-";
            }
        });
    }

    public static int displayRotation() {
        SDLActivity activity = mSingleton;
        if (activity == null) return 0;
        Display display = Build.VERSION.SDK_INT >= 30 ? activity.getDisplay()
                                                       : activity.getWindowManager().getDefaultDisplay();
        return display == null ? 0 : display.getRotation();
    }

    public static void restart() {
        SDLActivity activity = mSingleton;
        if (activity == null) return;
        Intent intent = new Intent(activity, RestartActivity.class);
        intent.putExtra(RestartActivity.PID, android.os.Process.myPid());
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        activity.startActivity(intent);
        Runtime.getRuntime().exit(0);
    }

    public static String saveToDownloads(String path, String name, String mime) {
        SDLActivity activity = mSingleton;
        if (activity == null || Build.VERSION.SDK_INT < 29) return null;
        String folder = Environment.DIRECTORY_DOWNLOADS + "/MoonCellar";
        ContentValues values = new ContentValues();
        values.put(MediaStore.MediaColumns.DISPLAY_NAME, name);
        values.put(MediaStore.MediaColumns.MIME_TYPE, mime);
        values.put(MediaStore.MediaColumns.RELATIVE_PATH, folder);
        ContentResolver resolver = activity.getContentResolver();
        Uri uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values);
        if (uri == null) return null;
        try (InputStream in = new FileInputStream(path); OutputStream out = resolver.openOutputStream(uri)) {
            if (out == null) throw new IOException("no stream");
            byte[] buf = new byte[1 << 16];
            int n;
            while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
        } catch (IOException | SecurityException e) {
            resolver.delete(uri, null, null);
            return null;
        }
        String shown = name;
        try (Cursor c = resolver.query(uri, new String[] {MediaStore.MediaColumns.DISPLAY_NAME}, null, null, null)) {
            if (c != null && c.moveToFirst() && c.getString(0) != null) shown = c.getString(0);
        } catch (Exception ignored) {
        }
        return folder + "/" + shown;
    }

    public static String pickedFile() {
        String picked = sPicked;
        return picked == null ? "-" : picked;
    }

    public static void pickTextureFolder() {
        sFolderPicked = "";
        final SDLActivity activity = mSingleton;
        if (activity == null) {
            sFolderPicked = "-";
            return;
        }
        activity.runOnUiThread(() -> {
            Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                    | Intent.FLAG_GRANT_PREFIX_URI_PERMISSION);
            try {
                activity.startActivityForResult(intent, PICK_TEXTURE_FOLDER);
            } catch (Exception e) {
                sFolderPicked = "-";
            }
        });
    }

    public static String pickedTextureFolder() {
        String picked = sFolderPicked;
        return picked == null ? "-" : picked;
    }

    private static final String TEXTURE_MANIFEST = ".folder";

    private static final class TextureEntry {
        String id;
        String name;
        long size;
        long modified;
    }

    public static String syncTextureFolder(String treeUri, String dir) {
        SDLActivity activity = mSingleton;
        if (activity == null) return "error:no activity";
        if (treeUri == null || treeUri.isEmpty()) return "error:no folder";
        final ContentResolver resolver = activity.getContentResolver();
        final Uri tree = Uri.parse(treeUri);
        final File dest = new File(dir);
        if (!dest.isDirectory() && !dest.mkdirs()) return "error:no textures folder";
        String docId;
        String name = "";
        String path = "";
        try {
            docId = DocumentsContract.getTreeDocumentId(tree);
            Uri doc = DocumentsContract.buildDocumentUriUsingTree(tree, docId);
            try (Cursor c = resolver.query(doc, new String[] {DocumentsContract.Document.COLUMN_DISPLAY_NAME},
                                           null, null, null)) {
                if (c != null && c.moveToFirst() && c.getString(0) != null) name = c.getString(0);
            }
            int colon = docId.indexOf(':');
            path = colon >= 0 ? docId.substring(colon + 1) : docId;
        } catch (Exception e) {
            return "error:bad folder";
        }
        List<TextureEntry> entries = new ArrayList<>();
        try {
            collectTextures(resolver, tree, docId, 0, entries, new HashSet<>());
        } catch (SecurityException e) {
            return "denied";
        } catch (Exception e) {
            return "error:" + shortMessage(e);
        }
        int copied = 0;
        try {
            for (TextureEntry e : entries) {
                File out = new File(dest, e.name);
                if (out.isFile() && out.length() == e.size && (e.modified <= 0 || out.lastModified() >= e.modified))
                    continue;
                Uri src = DocumentsContract.buildDocumentUriUsingTree(tree, e.id);
                File part = new File(dest, e.name + ".part");
                try (InputStream in = resolver.openInputStream(src); OutputStream os = new FileOutputStream(part)) {
                    if (in == null) throw new IOException("no stream");
                    byte[] buf = new byte[1 << 16];
                    int n;
                    while ((n = in.read(buf)) > 0) os.write(buf, 0, n);
                }
                out.delete();
                if (!part.renameTo(out)) {
                    part.delete();
                    throw new IOException("rename " + e.name);
                }
                if (e.modified > 0) out.setLastModified(e.modified);
                copied++;
            }
        } catch (SecurityException e) {
            return "denied";
        } catch (Exception e) {
            return "error:" + shortMessage(e);
        }
        Set<String> names = new HashSet<>();
        for (TextureEntry e : entries) names.add(e.name);
        File manifest = new File(dest, TEXTURE_MANIFEST);
        for (String old : readManifest(manifest)) {
            if (names.contains(old)) continue;
            File stale = new File(dest, old);
            if (stale.isFile()) stale.delete();
        }
        writeManifest(manifest, names);
        return "ok\t" + name + "\t" + path + "\t" + copied + "\t" + entries.size();
    }

    private static void collectTextures(ContentResolver resolver, Uri tree, String parent, int depth,
                                        List<TextureEntry> out, Set<String> taken) {
        if (depth > 8) return;
        Uri children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, parent);
        try (Cursor c = resolver.query(children,
                                       new String[] {DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                                               DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                                               DocumentsContract.Document.COLUMN_MIME_TYPE,
                                               DocumentsContract.Document.COLUMN_SIZE,
                                               DocumentsContract.Document.COLUMN_LAST_MODIFIED},
                                       null, null, null)) {
            if (c == null) return;
            while (c.moveToNext()) {
                String id = c.getString(0);
                String display = c.getString(1);
                String mime = c.getString(2);
                if (id == null || display == null) continue;
                if (DocumentsContract.Document.MIME_TYPE_DIR.equals(mime)) {
                    collectTextures(resolver, tree, id, depth + 1, out, taken);
                    continue;
                }
                if (!display.toLowerCase(Locale.ROOT).endsWith(".png")) continue;
                String file = display.replace('/', '_').replace('\\', '_');
                if (file.isEmpty() || file.startsWith(".") || !taken.add(file)) continue;
                TextureEntry e = new TextureEntry();
                e.id = id;
                e.name = file;
                e.size = c.getLong(3);
                e.modified = c.getLong(4);
                out.add(e);
            }
        }
    }

    private static String shortMessage(Exception e) {
        String message = e.getMessage();
        if (message == null || message.isEmpty()) message = e.getClass().getSimpleName();
        return message.length() > 120 ? message.substring(0, 120) : message;
    }

    private static List<String> readManifest(File file) {
        List<String> names = new ArrayList<>();
        try (BufferedReader r = new BufferedReader(
                     new InputStreamReader(new FileInputStream(file), StandardCharsets.UTF_8))) {
            String line;
            while ((line = r.readLine()) != null) if (!line.isEmpty()) names.add(line);
        } catch (IOException ignored) {
        }
        return names;
    }

    private static void writeManifest(File file, Set<String> names) {
        try (Writer w = new OutputStreamWriter(new FileOutputStream(file), StandardCharsets.UTF_8)) {
            for (String name : names) {
                w.write(name);
                w.write('\n');
            }
        } catch (IOException ignored) {
        }
    }

    @Override
    protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request == PICK_TEXTURE_FOLDER) {
            if (result != RESULT_OK || data == null || data.getData() == null) {
                sFolderPicked = "-";
                return;
            }
            Uri uri = data.getData();
            try {
                getContentResolver().takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION);
            } catch (SecurityException e) {
            }
            sFolderPicked = uri.toString();
            return;
        }
        if (request != PICK_GAME) return;
        if (result != RESULT_OK || data == null || data.getData() == null) {
            sPicked = "-";
            return;
        }
        final Uri uri = data.getData();
        new Thread(() -> sPicked = copy(uri), "medecomp-copy-game").start();
    }

    private String copy(Uri uri) {
        String name = "game.ipa";
        try (Cursor c = getContentResolver().query(uri, new String[] {OpenableColumns.DISPLAY_NAME}, null, null, null)) {
            if (c != null && c.moveToFirst() && c.getString(0) != null) name = c.getString(0);
        } catch (Exception ignored) {
        }
        name = name.replace('/', '_').replace('\\', '_');
        File dir = new File(sPickDir);
        if (!dir.isDirectory() && !dir.mkdirs()) return "-";
        File part = new File(dir, name + ".part");
        try (InputStream in = getContentResolver().openInputStream(uri);
             OutputStream out = new FileOutputStream(part)) {
            if (in == null) return "-";
            byte[] buf = new byte[1 << 20];
            int n;
            while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
        } catch (IOException | SecurityException e) {
            part.delete();
            return "-";
        }
        File done = new File(dir, name);
        done.delete();
        return part.renameTo(done) ? done.getAbsolutePath() : "-";
    }
}
