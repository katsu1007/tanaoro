package jp.tanaoro.guest;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.widget.FrameLayout;
import android.widget.Button;
import com.journeyapps.barcodescanner.CaptureActivity;
import com.journeyapps.barcodescanner.DecoratedBarcodeView;
import com.journeyapps.barcodescanner.Size;

public final class LiveCapture extends CaptureActivity {
    private int dp(int v){return (int)(v*getResources().getDisplayMetrics().density+.5f);}
    @Override protected DecoratedBarcodeView initializeContent(){
        FrameLayout root=new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);
        DecoratedBarcodeView live=new DecoratedBarcodeView(this);
        root.addView(live,new FrameLayout.LayoutParams(-1,-1));
        int edge=Math.min(dp(237),getResources().getDisplayMetrics().widthPixels-dp(44));
        live.getBarcodeView().setFramingRectSize(new Size(edge,edge));
        live.getViewFinder().setVisibility(android.view.View.GONE);
        android.view.View frame=new android.view.View(this);
        GradientDrawable border=new GradientDrawable();border.setColor(Color.TRANSPARENT);
        border.setStroke(dp(3),0xff2bdf85);border.setCornerRadius(dp(17));frame.setBackground(border);
        root.addView(frame,new FrameLayout.LayoutParams(edge,edge,Gravity.CENTER));
        Button close=new Button(this);close.setText("閉じる");close.setOnClickListener(v->finish());
        FrameLayout.LayoutParams bar=new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.END);
        bar.setMargins(dp(12),dp(36),dp(12),dp(12));root.addView(close,bar);
        setContentView(root);
        return live;
    }
}
