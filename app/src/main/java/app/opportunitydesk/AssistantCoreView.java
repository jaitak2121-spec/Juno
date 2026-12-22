package app.opportunitydesk;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RadialGradient;
import android.graphics.Shader;
import android.os.SystemClock;
import android.view.View;

/** State-driven counterpart of the Mac voice halo. */
final class AssistantCoreView extends View {
    enum Phase {
        IDLE(0xffb4a3ee, 0.02f), LISTENING(0xff85fad6, 0.09f),
        THINKING(0xffc9abff, 0.06f), SPEAKING(0xff8fd4ff, 0.15f);

        final int color;
        final float energy;
        Phase(int color, float energy) { this.color = color; this.energy = energy; }
    }

    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path ribbon = new Path();
    private Phase phase = Phase.IDLE;
    private long started;

    AssistantCoreView(Context context) {
        super(context);
        paint.setStrokeCap(Paint.Cap.ROUND);
    }

    void setPhase(Phase value) {
        if (phase == value) return;
        phase = value;
        started = SystemClock.uptimeMillis();
        invalidate();
    }

    @Override protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        boolean animate = phase != Phase.IDLE && ValueAnimator.areAnimatorsEnabled() && isShown();
        float time = animate ? (SystemClock.uptimeMillis() - started) / 1000f : 0;
        float cx = getWidth() / 2f, cy = getHeight() / 2f;
        float radius = Math.min(cx, cy) * 0.72f;
        paint.setStyle(Paint.Style.FILL);
        paint.setShader(new RadialGradient(cx, cy, radius * 1.35f,
            new int[]{(phase.color & 0xffffff) | 0x44000000, phase.color & 0xffffff},
            null, Shader.TileMode.CLAMP));
        canvas.drawCircle(cx, cy, radius * 1.35f, paint);
        paint.setShader(null);
        paint.setStyle(Paint.Style.STROKE);
        paint.setStrokeWidth(Math.max(1f, radius * 0.035f));
        for (int band = 0; band < 3; band++) {
            ribbon.reset();
            for (int sample = 0; sample <= 72; sample++) {
                double angle = sample * Math.PI * 2 / 72;
                double wave = Math.sin(angle * 3 + band * 2.094 + time * 1.6);
                float distance = radius * (0.78f + band * 0.09f + phase.energy * (float) wave);
                float x = cx + distance * (float) Math.cos(angle);
                float y = cy + distance * (float) Math.sin(angle);
                if (sample == 0) ribbon.moveTo(x, y); else ribbon.lineTo(x, y);
            }
            ribbon.close();
            paint.setColor(phase.color);
            paint.setAlpha(80 + band * 80);
            canvas.drawPath(ribbon, paint);
        }
        paint.setAlpha(255);
        paint.setStrokeWidth(radius * 0.07f);
        for (int i = -2; i <= 2; i++) {
            float x = cx + i * radius * 0.15f;
            float height = radius * (0.12f + 0.16f * (1 - Math.abs(i) / 3f)
                + phase.energy * 0.5f * (float) Math.sin(time * 5 + i));
            canvas.drawLine(x, cy - height, x, cy + height, paint);
        }
        if (animate) postInvalidateOnAnimation();
    }
}
