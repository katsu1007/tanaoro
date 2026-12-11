package jp.tanaoro.guest;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.net.Uri;
import android.os.Bundle;
import android.text.InputType;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;
import com.google.zxing.client.android.Intents;
import com.journeyapps.barcodescanner.ScanOptions;
import org.json.JSONObject;
import java.io.ByteArrayInputStream;
import java.util.Collections;

public final class MainActivity extends Activity {
    private WebView web;
    private TextView hint;
    private volatile GuestInvite invite;
    private boolean scanning;
    private int dp(int v){return (int)(v*getResources().getDisplayMetrics().density+.5f);}
    private SharedPreferences prefs(){return getSharedPreferences("guest_invite",MODE_PRIVATE);}

    @Override public void onCreate(Bundle state){
        super.onCreate(state);
        LinearLayout root=new LinearLayout(this);root.setOrientation(LinearLayout.VERTICAL);root.setBackgroundColor(0xffeff3f8);
        root.setOnApplyWindowInsetsListener((v,insets)->{v.setPadding(0,insets.getSystemWindowInsetTop(),0,insets.getSystemWindowInsetBottom());return insets;});
        LinearLayout top=new LinearLayout(this);top.setPadding(dp(8),dp(2),dp(8),0);
        Button join=new Button(this);join.setText("招待QRを読む");join.setOnClickListener(v->scan(100));
        Button type=new Button(this);type.setText("リンクを入力");type.setOnClickListener(v->pasteLink());
        top.addView(join,new LinearLayout.LayoutParams(0,-2,1));top.addView(type,new LinearLayout.LayoutParams(0,-2,1));root.addView(top);
        hint=new TextView(this);hint.setPadding(dp(15),dp(4),dp(15),dp(8));hint.setTextColor(Color.rgb(34,53,81));
        hint.setText("親機と同じ専用Wi-Fiで、担当者ごとの招待QRを読んでください。");root.addView(hint);
        web=new WebView(this);
        web.getSettings().setJavaScriptEnabled(true);web.getSettings().setDomStorageEnabled(true);
        web.getSettings().setAllowFileAccess(false);web.getSettings().setAllowContentAccess(false);
        web.getSettings().setJavaScriptCanOpenWindowsAutomatically(false);web.getSettings().setSupportMultipleWindows(false);
        web.setWebViewClient(new WebViewClient(){
            @Override public boolean shouldOverrideUrlLoading(WebView view,WebResourceRequest r){
                if(!r.isForMainFrame())return true;
                if("tanaoro-native://scan/product".equals(r.getUrl().toString())&&isPage(Uri.parse(view.getUrl()==null?"":view.getUrl()))){scan(101);return true;}
                return !isPage(r.getUrl());
            }
            @Override public WebResourceResponse shouldInterceptRequest(WebView view,WebResourceRequest r){
                Uri u=r.getUrl();String p=u.getEncodedPath();
                if(sameOrigin(u)&&("/".equals(p)||"/api".equals(p)||"/jsqr.js".equals(p)))return null;
                return new WebResourceResponse("text/plain","UTF-8",403,"Blocked",Collections.emptyMap(),new ByteArrayInputStream(new byte[0]));
            }
            @Override public void onPageFinished(WebView view,String url){
                if(isPage(Uri.parse(url))){
                    view.evaluateJavascript("window.tanaUseAndroidCamera && window.tanaUseAndroidCamera()",null);
                    hint.setText("同じ専用Wi-Fiで参加。商品は画面内のボタンから読み取ってください。");
                }
            }
            @Override public void onReceivedError(WebView view,WebResourceRequest r,WebResourceError error){
                if(r.isForMainFrame())hint.setText("接続できません。親機の共有とWi-Fiを確認して、招待を開き直してください。");
            }
        });
        root.addView(web,new LinearLayout.LayoutParams(-1,0,1));setContentView(root);
        GuestInvite saved=GuestInvite.parse(prefs().getString("link",null));if(saved!=null)load(saved);
    }
    private boolean sameOrigin(Uri u){
        GuestInvite current=invite;
        return current!=null&&"http".equals(u.getScheme())&&current.address.equals(u.getHost())
            &&u.getPort()==8765&&u.getUserInfo()==null&&u.getEncodedQuery()==null;
    }
    private boolean isPage(Uri u){return sameOrigin(u)&&"/".equals(u.getEncodedPath());}
    private void load(GuestInvite value){
        invite=value;prefs().edit().putString("link",value.link()).apply();hint.setText("親機に接続しています…");
        web.loadUrl(value.link());
    }
    private void pasteLink(){
        EditText input=new EditText(this);input.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_URI);input.setSingleLine(true);
        new AlertDialog.Builder(this).setTitle("担当者専用の招待リンクを貼り付け")
            .setView(input).setNegativeButton("キャンセル",null).setPositiveButton("参加する",(dialog,button)->acceptInvite(input.getText().toString())).show();
    }
    private void acceptInvite(String value){
        GuestInvite parsed=GuestInvite.parse(value);
        if(parsed==null){hint.setText("招待リンクではありません。親機に表示された担当者用QRか招待リンクを使ってください。");return;}
        load(parsed);
    }
    private void scan(int request){
        if(scanning)return;scanning=true;
        try{
            ScanOptions options=new ScanOptions().setDesiredBarcodeFormats(ScanOptions.QR_CODE).setBeepEnabled(false)
                .setOrientationLocked(false).setCaptureActivity(LiveCapture.class);
            startActivityForResult(options.createScanIntent(this),request);
        }catch(Exception ignored){scanning=false;hint.setText("カメラを開けません。カメラの利用を許可してください。");}
    }
    @Override protected void onActivityResult(int request,int result,Intent data){
        super.onActivityResult(request,result,data);
        if(request!=100&&request!=101)return;scanning=false;
        if(result!=RESULT_OK||data==null)return;
        String code=data.getStringExtra(Intents.Scan.RESULT);
        if(code==null||code.length()>512)return;
        if(request==100){acceptInvite(code);return;}
        if(web.getUrl()!=null&&isPage(Uri.parse(web.getUrl()))){
            web.evaluateJavascript("window.tanaHostRead("+JSONObject.quote(code)+")",null);
        }
    }
}
