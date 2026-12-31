package io.tinydroid.tlsprobe;

import android.app.Activity;
import android.graphics.Color;
import android.os.Bundle;
import android.util.Log;
import android.widget.TextView;
import android.widget.LinearLayout;
import javax.net.ssl.SSLContext;
import java.util.Arrays;

public class Home extends Activity {
    private LinearLayout layout;
    private void line(String s,int size,int color){
        TextView v=new TextView(this);
        v.setText(s);
        v.setTextSize(size);
        v.setTextColor(color);
        v.setPadding(0,10,0,12);
        layout.addView(v);
    }
    public void onCreate(Bundle b) {
        super.onCreate(b);
        layout=new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);
        layout.setBackgroundColor(Color.rgb(14,26,45));
        int d=(int)(22*getResources().getDisplayMetrics().density);
        layout.setPadding(d,2*d,d,d);
        setContentView(layout);
        line("TINYDROID   /   ТЕСТ",14,0xFFA5BCE0);
        try {
            SSLContext context=SSLContext.getInstance("TLS");
            context.init(null,null,null);
            String protocols=Arrays.toString(context.createSSLEngine().getSupportedProtocols());
            String provider=context.getProvider().getName();
            Log.i("TLSProbe","TLS_OK "+provider+" "+protocols);
            line("TLS работает",29,0xFF5CEDC9);
            line(provider,20,Color.WHITE);
            line("Создан локальный контекст TLS. Доступны протоколы",16,0xFFCADAF1);
            line(protocols,16,Color.WHITE);
        } catch(Throwable e) {
            Log.e("TLSProbe","TLS_FAILED",e);
            line("Ошибка TLS",27,0xFFFFAB91);
            line(e.toString(),15,Color.WHITE);
        }
        line("Тест не подключается к сети и не проверяет соединение с сервером.",15,0xFFA5BCE0);
    }
}
