package jp.tanaoro.guest;
class InviteTest {
  public static void main(String[] args) {
    String f="/#12345678123456781234567812345678";
    if(GuestInvite.parse("http://192.168.2.13:8765"+f)==null)throw new AssertionError();
    for(String value:new String[]{"https://192.168.2.13:8765"+f,"http://127.0.0.1:8765"+f,"http://192.168.2.13:80"+f,"http://192.168.2.13:8765/api"+f,"http://public.example:8765"+f,"http://u@192.168.2.13:8765"+f})
      if(GuestInvite.parse(value)!=null)throw new AssertionError(value);
    System.out.println("PASS invite limits origin, path and token");
  }
}
