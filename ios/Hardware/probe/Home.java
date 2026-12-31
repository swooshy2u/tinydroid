package io.tinydroid.deviceprobe;
import android.app.Activity;
import android.bluetooth.*;
import android.bluetooth.le.*;
import android.graphics.Bitmap;
import android.os.Bundle;
import android.content.Intent;
import android.widget.*;
import java.util.HashSet;

public class Home extends Activity {
    TextView status;
    ImageView image;
    BluetoothLeScanner scanner;
    HashSet<String> seen=new HashSet<>();
    ScanCallback listener=new ScanCallback(){
        public void onScanResult(int type,ScanResult result){
            seen.add(result.getDevice().getAddress());
            status.setText("Найдено BLE-устройств   "+seen.size());
            if(seen.size()==1)android.util.Log.i("DeviceProbe","SCAN_OK");
        }
        public void onScanFailed(int error){status.setText("BLE недоступен");}
    };
    public void onCreate(Bundle b){
        super.onCreate(b);
        LinearLayout box=new LinearLayout(this);
        box.setOrientation(1);box.setPadding(32,40,32,24);box.setBackgroundColor(0xff112138);
        TextView title=new TextView(this);title.setText("Проверка устройств");title.setTextSize(24);
        box.addView(title,-1,96);
        Button photo=new Button(this);photo.setText("Сделать фото");
        photo.setOnClickListener(v->startActivityForResult(new Intent("android.media.action.IMAGE_CAPTURE"),91));
        box.addView(photo,-1,124);
        Button ble=new Button(this);ble.setText("Поиск BLE / Стоп");
        ble.setOnClickListener(v->{
            if(scanner!=null){stop();return;}
            BluetoothAdapter a=BluetoothAdapter.getDefaultAdapter();
            if(a==null||!a.isEnabled()){status.setText("Включи BLE через «Ещё» и повтори");return;}
            scanner=a.getBluetoothLeScanner();
            if(scanner==null){status.setText("Сканер недоступен");return;}
            seen.clear(); status.setText("Поиск рядом…");scanner.startScan(listener);
        });
        box.addView(ble,-1,124);
        status=new TextView(this);status.setText("Для BLE открой «Ещё» и включи Bluetooth. Снимок останется на экране до закрытия приложения.");status.setTextSize(16);status.setPadding(10,25,10,16);
        box.addView(status);image=new ImageView(this);box.addView(image,-1,-2);setContentView(box);
    }
    private void stop(){if(scanner!=null){scanner.stopScan(listener);scanner=null;status.setText("Поиск остановлен");}}
    protected void onStop(){stop();super.onStop();}
    protected void onActivityResult(int req,int code,Intent i){
        if(code==RESULT_OK&&i!=null&&i.hasExtra("data")){
            Bitmap b=i.getParcelableExtra("data");image.setImageBitmap(b);status.setText("Фото получено  "+b.getWidth()+" × "+b.getHeight());
            android.util.Log.i("DeviceProbe","PHOTO_OK");
        } else {status.setText("Снимок отменён");android.util.Log.i("DeviceProbe","CANCEL_OK");}
    }
}
