package com.example.xtremflow

import android.graphics.Color
import android.view.Gravity
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.widget.FrameLayout
import com.alexmercerind.mediakitandroidhelper.MediaKitAndroidHelper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Surfaces where the player shows its picture by itself, under what the app
 * draws (TV). The Dart side, `video_layer.dart`, says why.
 *
 * From back to front: the surface, the window (black, with a hole over the
 * surface), then the Flutter view, transparent: see [MainActivity].
 */
class VideoLayer(
    private val activity: FlutterActivity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, "xtremflow/video_layer")
    private val panes = HashMap<Int, Pane>()

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<Int>("id")
        if (id == null) {
            result.error("no_id", "No layer id", null)
            return
        }
        when (call.method) {
            "open" -> {
                val flutterView = activity.findViewById<View>(FlutterActivity.FLUTTER_VIEW_ID)
                val parent = flutterView?.parent as? ViewGroup
                if (parent == null) {
                    result.error("no_view", "No Flutter view on screen", null)
                    return
                }
                panes.remove(id)?.close()
                val pane = Pane(id)
                panes[id] = pane
                // Right under the Flutter view, so over the older ones.
                parent.addView(
                    pane.frame,
                    parent.indexOfChild(flutterView),
                    ViewGroup.LayoutParams(MATCH_PARENT, MATCH_PARENT),
                )
                result.success(null)
            }

            "place" -> {
                panes[id]?.place(
                    left = call.argument<Int>("left") ?: 0,
                    top = call.argument<Int>("top") ?: 0,
                    width = call.argument<Int>("width") ?: MATCH_PARENT,
                    height = call.argument<Int>("height") ?: MATCH_PARENT,
                )
                result.success(null)
            }

            // Only once the player has let go of the surface.
            "close" -> {
                panes.remove(id)?.close()
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    private inner class Pane(private val id: Int) : SurfaceHolder.Callback {
        val frame = FrameLayout(activity)
        private val view = SurfaceView(activity)

        /** The surface as native code names it (a JNI reference), 0 before. */
        private var address = 0L

        init {
            frame.setBackgroundColor(Color.BLACK)
            frame.addView(view, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
            view.holder.addCallback(this)
        }

        /** May go past the edges of the screen (« Zoom »). */
        fun place(left: Int, top: Int, width: Int, height: Int) {
            view.layoutParams = FrameLayout.LayoutParams(
                width,
                height,
                Gravity.LEFT or Gravity.TOP,
            ).apply {
                leftMargin = left
                topMargin = top
            }
        }

        override fun surfaceCreated(holder: SurfaceHolder) = Unit

        // Always follows surfaceCreated, with the size.
        override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
            if (address == 0L) address = MediaKitAndroidHelper.newGlobalObjectRef(holder.surface)
            tell(address, width, height)
        }

        override fun surfaceDestroyed(holder: SurfaceHolder) = tell(0L, 0, 0)

        private fun tell(address: Long, width: Int, height: Int) = channel.invokeMethod(
            "surface",
            mapOf("id" to id, "address" to address, "width" to width, "height" to height),
        )

        fun close() {
            view.holder.removeCallback(this)
            (frame.parent as? ViewGroup)?.removeView(frame)
            if (address != 0L) MediaKitAndroidHelper.deleteGlobalObjectRef(address)
            address = 0L
        }
    }
}
