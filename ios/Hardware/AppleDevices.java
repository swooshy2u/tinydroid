package tinydroid;
import android.app.Activity;
import android.bluetooth.*;
import android.bluetooth.le.*;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.os.SystemClock;
import android.util.Base64;
import java.io.OutputStream;
import java.lang.reflect.Method;
import java.util.*;

public final class AppleDevices {
    private static native void request(String message);
    private static native byte[] takeBytes();
    private static native boolean radio();
    private static native BluetoothAdapter adapterObject();
    private static native BluetoothLeScanner scannerObject();
    private static native BluetoothDevice remoteObject(String address);
    private static native BluetoothGatt gattObject();
    static final class State {
        static final UUID CCCD=UUID.fromString("00002902-0000-1000-8000-00805f9b34fb");
        static final BluetoothAdapter adapter=adapterObject();
        static final BluetoothLeScanner scanner=scannerObject();
        static final Map<ScanCallback,List<ScanFilter>> scans=new LinkedHashMap<>();
        static final Map<String,String> names=new HashMap<>();
        static final Map<String,Peer> peers=new HashMap<>();
        static Activity activity;
        static Intent intent;
        static int code;
    }
    static final class Peer {
        BluetoothGatt g;
        BluetoothDevice device;
        BluetoothGattCallback callback;
        List<BluetoothGattService> list=new ArrayList<>();
        Map<String,BluetoothGattDescriptor> pending=new HashMap<>();
        boolean ready;
        String address(){return device.getAddress();}
    }
    public static boolean supportsBLE(){return true;}
    public static BluetoothAdapter adapter(){return State.adapter;}
    public static BluetoothLeScanner scanner(){return radio()?State.scanner:null;}
    public static BluetoothDevice remote(String address){
        if(address==null || !address.matches("(?i)([0-9a-f]{2}:){5}[0-9a-f]{2}")) throw new IllegalArgumentException();
        return remoteObject(address.toUpperCase(Locale.ROOT));
    }
    public static String name(BluetoothDevice d){return State.names.get(d.getAddress());}
    public static synchronized void scan(List<ScanFilter> filters, ScanCallback cb){
        if(cb==null) throw new IllegalArgumentException();
        if(!radio()){cb.onScanFailed(2); return;}
        if(State.scans.containsKey(cb)){cb.onScanFailed(1);return;}
        State.scans.put(cb,filters);
        if(State.scans.size()==1)request("scan");
    }
    public static synchronized void stop(ScanCallback cb){
        State.scans.remove(cb);
        if(State.scans.isEmpty()) request("stop");
    }
    private static Peer peer(BluetoothGatt g){
        for(Peer p:State.peers.values()) if(p.g==g) return p;
        return null;
    }
    public static synchronized BluetoothGatt connect(BluetoothDevice d,BluetoothGattCallback cb){
        if(!radio() || cb==null || State.peers.containsKey(d.getAddress()))return null;
        Peer p=new Peer();
        p.g=gattObject();p.callback=cb;p.device=d;
        State.peers.put(p.address(),p);
        request("connect "+p.address());
        return p.g;
    }
    public static synchronized BluetoothDevice device(BluetoothGatt g){Peer p=peer(g);return p==null?null:p.device;}
    public static synchronized void disconnect(BluetoothGatt g){Peer p=peer(g); if(p!=null)request("disconnect "+p.address());}
    public static synchronized void close(BluetoothGatt g){Peer p=peer(g);if(p!=null){disconnect(g); State.peers.remove(p.address());}}
    public static synchronized boolean discover(BluetoothGatt g){
        Peer p=peer(g);if(p==null||!p.ready)return false;
        p.list.clear();request("discover "+p.address());return true;
    }
    public static synchronized List<BluetoothGattService> services(BluetoothGatt g){
        Peer p=peer(g);return p==null?new ArrayList<BluetoothGattService>():new ArrayList<>(p.list);
    }
    public static synchronized BluetoothGattService service(BluetoothGatt g,UUID id){
        for(BluetoothGattService s:services(g))if(s.getUuid().equals(id))return s;
        return null;
    }
    private static String path(BluetoothGattCharacteristic c){return c.getService().getUuid()+" "+c.getUuid();}
    private static boolean send(BluetoothGatt g,BluetoothGattCharacteristic c,String op,String extra){
        Peer p=peer(g);if(p==null||!p.ready||c==null||!p.list.contains(c.getService()))return false;
        request(op+" "+p.address()+" "+path(c)+extra);return true;
    }
    public static synchronized boolean read(BluetoothGatt g,BluetoothGattCharacteristic c){return send(g,c,"read","");}
    public static synchronized boolean write(BluetoothGatt g,BluetoothGattCharacteristic c){
        byte[] value=c.getValue();if(value==null||value.length>512)return false;
        return send(g,c,c.getWriteType()==1?"send":"write"," "+Base64.encodeToString(value,Base64.NO_WRAP));
    }
    public static synchronized boolean notifyValue(BluetoothGatt g,BluetoothGattCharacteristic c,boolean on){
        return send(g,c,"notify",on?" 1":" 0");
    }
    public static synchronized boolean descriptor(BluetoothGatt g,BluetoothGattDescriptor d){
        if(!d.getUuid().equals(State.CCCD)||d.getValue()==null||d.getValue().length!=2)return false;
        BluetoothGattCharacteristic c=d.getCharacteristic();
        if(!send(g,c,"subscribe",d.getValue()[0]==0?" 0":" 1"))return false;
        peer(g).pending.put(path(c),d);return true;
    }
    public static synchronized boolean mtu(BluetoothGatt g,int n){
        Peer p=peer(g);if(p==null||!p.ready)return false;
        request("mtu "+p.address());return true;
    }
    public static synchronized void picture(Activity a,Intent i,int code){
        if(State.activity!=null){deliver(a,code,0,null);return;}
        State.activity=a;State.intent=i;State.code=code;
        request("camera");
    }
    private static void deliver(Activity a,int code,int result,Intent i){
        if(code<0 || a==null || a.isFinishing())return;
        try {
            Method m=Activity.class.getDeclaredMethod("onActivityResult",int.class,int.class,Intent.class);
            m.setAccessible(true);
            m.invoke(a,code,result,i);
        } catch(Exception error){android.util.Log.e("Devices","Photo callback failed");}
    }
    private static void photo(){
        byte[] jpeg=takeBytes();
        Activity a=State.activity;
        if(a==null)return;
        Intent input=State.intent;
        State.activity=null;State.intent=null;
        Intent result=new Intent();
        try {
            if(jpeg==null || jpeg.length==0)throw new java.io.IOException();
            Uri uri=input.getParcelableExtra("output");
            if(uri!=null) {
                if(!"content".equals(uri.getScheme()))throw new java.io.IOException();
                try(OutputStream out=a.getContentResolver().openOutputStream(uri)){out.write(jpeg);}
            } else {
                BitmapFactory.Options opt=new BitmapFactory.Options();
                opt.inJustDecodeBounds=true;BitmapFactory.decodeByteArray(jpeg,0,jpeg.length,opt);
                opt.inJustDecodeBounds=false;opt.inSampleSize=1;
                while(Math.max(opt.outWidth,opt.outHeight)/opt.inSampleSize>500) opt.inSampleSize*=2;
                Bitmap b=BitmapFactory.decodeByteArray(jpeg,0,jpeg.length,opt);
                if(b==null)throw new java.io.IOException();
                result.putExtra("data",b);
            }
        } catch(Exception e){deliver(a,State.code,0,null);return;}
        deliver(a,State.code,Activity.RESULT_OK,result);
    }
    public static synchronized void receive(String message){
        if(message.equals("photo")){photo();return;}
        if(message.equals("off")){
            State.scans.clear();State.names.clear();
            List<Peer> all=new ArrayList<>(State.peers.values());State.peers.clear();
            for(Peer p:all)p.callback.onConnectionStateChange(p.g,8,0);
            return;
        }
        String[] a=message.split(" ",-1);
        if(a.length<2)return;
        if(a[0].equals("adv")){
            ScanRecord r=ScanRecord.parseFromBytes(Base64.decode(a[3],Base64.NO_WRAP));
            if(r==null)return;
            if(r.getDeviceName()!=null) State.names.put(a[1],r.getDeviceName());
            ScanResult hit=new ScanResult(remoteObject(a[1]),r,Integer.parseInt(a[2]),SystemClock.elapsedRealtime()*1000000L);
            for(ScanCallback cb:new ArrayList<>(State.scans.keySet())){
                List<ScanFilter> filters=State.scans.get(cb);
                if(filters==null||filters.isEmpty())cb.onScanResult(1,hit);
                else for(ScanFilter f:filters)if(f.matches(hit)){cb.onScanResult(1,hit);break;}
            }
            return;
        }
        Peer p=State.peers.get(a[1]);if(p==null)return;
        BluetoothGatt g=p.g;
        switch(a[0]){
        case "state":
            p.ready=a[2].equals("2");
            p.callback.onConnectionStateChange(g,Integer.parseInt(a[3]),Integer.parseInt(a[2]));return;
        case "mtu":p.callback.onMtuChanged(g,Integer.parseInt(a[2]),0);return;
        case "done":p.callback.onServicesDiscovered(g,Integer.parseInt(a[2]));return;
        case "service":p.list.add(new BluetoothGattService(UUID.fromString(a[2]),0));return;
        }
        BluetoothGattService s=service(g,UUID.fromString(a[2]));if(s==null)return;
        UUID id=UUID.fromString(a[3]);
        if(a[0].equals("char")){
            int props=Integer.parseInt(a[4]);
            BluetoothGattCharacteristic c=new BluetoothGattCharacteristic(id,props,0);
            s.addCharacteristic(c);
            if((props&48)!=0)c.addDescriptor(new BluetoothGattDescriptor(State.CCCD,17));
            return;
        }
        BluetoothGattCharacteristic c=s.getCharacteristic(id);if(c==null)return;
        int status=Integer.parseInt(a[4]);
        if(a[0].equals("sub")){
            BluetoothGattDescriptor d=p.pending.remove(path(c));
            if(d!=null)p.callback.onDescriptorWrite(g,d,status);
        } else if(a[0].equals("written"))p.callback.onCharacteristicWrite(g,c,status);
        else if(a[0].equals("value")||a[0].equals("read")){
            if(status==0)c.setValue(Base64.decode(a[5],Base64.NO_WRAP));
            if(a[0].equals("read"))p.callback.onCharacteristicRead(g,c,status);
            else if(status==0)p.callback.onCharacteristicChanged(g,c);
        }
    }
}
