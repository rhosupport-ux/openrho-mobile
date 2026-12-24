import android.media.*;
public class Rec {
  public static void main(String[] a) throws Exception {
    int source = Integer.parseInt(a[0]), rate = Integer.parseInt(a[1]), seconds = Integer.parseInt(a[2]);
    try { android.os.Looper.prepareMainLooper(); } catch (Throwable t) { }
    int size = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT);
    AudioRecord r = new AudioRecord(source, rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, Math.max(size, rate / 5) * 2);
    r.startRecording(); short[] b = new short[rate / 10]; StringBuilder s = new StringBuilder();
    for (int i = 0; i < seconds; i++) { int peak = 0; for (int k = 0; k < 10; k++) { int n = r.read(b, 0, b.length); if (n < 0) { peak = n; break; } for (int j = 0; j < n; j++) peak = Math.max(peak, Math.abs((int) b[j])); } s.append(peak).append(' '); }
    r.stop(); System.out.println("peaks each second: " + s); System.exit(0);
  }
}
