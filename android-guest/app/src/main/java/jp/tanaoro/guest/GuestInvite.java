package jp.tanaoro.guest;
import java.net.URI;
import java.util.Locale;

final class GuestInvite {
    final String address,key;
    GuestInvite(String address,String key){this.address=address;this.key=key;}
    String link(){return "http://"+address+":8765/#"+key;}
    static GuestInvite parse(String raw){
        if(raw==null||raw.length()>300)return null;
        try{
            URI u=new URI(raw.trim());
            String host=u.getHost(),key=u.getRawFragment();
            if(!"http".equals(u.getScheme())||host==null||u.getRawUserInfo()!=null||u.getPort()!=8765
                    ||!"/".equals(u.getRawPath())||u.getRawQuery()!=null||key==null||!key.matches("[0-9a-fA-F]{32}"))return null;
            String[] p=host.split("\\.",-1);if(p.length!=4)return null;
            int[] b=new int[4];
            for(int j=0;j<4;j++){
                if(!p[j].matches("0|[1-9][0-9]{0,2}"))return null;
                b[j]=Integer.parseInt(p[j]);if(b[j]>255)return null;
            }
            if(!(b[0]==10||(b[0]==172&&b[1]>=16&&b[1]<=31)||(b[0]==192&&b[1]==168)))return null;
            return new GuestInvite(host,key.toLowerCase(Locale.ROOT));
        }catch(Exception ignored){return null;}
    }
}
