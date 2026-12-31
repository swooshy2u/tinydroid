package io.tinydroid.inputprobe;

import android.app.Activity;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.os.Bundle;
import android.text.InputType;
import android.util.Log;
import android.view.MotionEvent;
import android.view.View;
import android.view.inputmethod.InputMethodManager;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;

public class Home extends Activity {
    private LinearLayout stack;
    private int dp(int p) { return Math.round(p*getResources().getDisplayMetrics().density); }
    private void label(String text, int size, int color) {
        TextView v = new TextView(this);
        v.setText(text);
        v.setTextColor(color);
        v.setTextSize(size);
        v.setPadding(0,dp(5),0,dp(6));
        stack.addView(v);
    }
    private void editor(String title, int kind) {
        EditText e=new EditText(this);
        e.setSingleLine(true);
        e.setInputType(kind);
        e.setHint(title);
        e.setTextColor(0xfff5faff);
        e.setHintTextColor(0xffb2c4dd);
        e.setTextSize(17);
        e.setOnClickListener(v -> ((InputMethodManager)getSystemService(Context.INPUT_METHOD_SERVICE)).showSoftInput(v, 0));
        stack.addView(e, -1, dp(54));
    }
    public void onCreate(Bundle state) {
        super.onCreate(state);
        stack=new LinearLayout(this);
        stack.setOrientation(LinearLayout.VERTICAL);
        stack.setBackgroundColor(0xff0d192c);
        stack.setPadding(dp(20),dp(16),dp(20),dp(14));
        stack.setFocusableInTouchMode(true);
        setContentView(stack);
        label("TINYDROID    /    03",13,0xff65ebc5);
        label("Проверка ввода",25,0xfff0f5fe);
        editor("Введи цифры",InputType.TYPE_CLASS_NUMBER);
        editor("Введи текст",InputType.TYPE_CLASS_TEXT);
        label("Коснись поля ниже несколькими пальцами",15,0xffb2c4dd);
        stack.addView(new Pad(this),new LinearLayout.LayoutParams(-1,0,1));
        stack.requestFocus();
    }
    final class Pad extends View {
        Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
        float[] x=new float[10], y=new float[10];
        int[] colors={0xff68edc7,0xff87b4ff,0xffffb078,0xfff29cd5,0xffd6f585};
        int count, peak;
        Pad(Context c){super(c);setBackgroundColor(0xff182b46);}
        public boolean onTouchEvent(MotionEvent e){
            int a=e.getActionMasked();
            if(a==MotionEvent.ACTION_DOWN) {
                ((InputMethodManager)getSystemService(Context.INPUT_METHOD_SERVICE)).hideSoftInputFromWindow(getWindowToken(),0);
                stack.requestFocus();
            }
            count=0;
            if(a!=MotionEvent.ACTION_CANCEL && a!=MotionEvent.ACTION_UP) {
                for(int i=0;i<e.getPointerCount() && count<10;i++){
                    if(a==MotionEvent.ACTION_POINTER_UP && e.getActionIndex()==i) continue;
                    x[count]=e.getX(i); y[count]=e.getY(i); count++;
                }
            }
            peak=Math.max(peak,count);
            if(a!=MotionEvent.ACTION_MOVE) Log.i("InputProbe","contacts="+count+" peak="+peak);
            invalidate();
            return true;
        }
        protected void onDraw(Canvas c){
            paint.setTextSize(dp(16)); paint.setColor(0xffdeedff);
            c.drawText("Касаний  "+count+"     Макс.  "+peak,dp(15),dp(30),paint);
            for(int i=0;i<count;i++){
                paint.setColor(colors[i%5]);
                c.drawCircle(x[i],y[i],dp(24),paint);
            }
        }
    }
}
