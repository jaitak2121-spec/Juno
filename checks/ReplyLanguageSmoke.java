package app.opportunitydesk;
import java.io.FileInputStream;
class ReplyLanguageSmoke {
    public static void main(String[] args) throws Exception {
        var router = new ReplyLanguage(new FileInputStream("app/src/main/assets/hinglish.tsv"));
        var parts = router.split("Your meeting starts at six. उससे पहले पढ़ लेते हैं। Kal ka plan bhi ready hai. What should I do now?");
        if (parts.size()!=4 || parts.get(0).hindi() || !parts.get(1).hindi() ||
            !parts.get(2).text().equals("कल का प्लान भी रेडी है.") || parts.get(3).hindi()) throw new AssertionError(parts);
        if (router.split("Play my favourite band").get(0).hindi()) throw new AssertionError();
        System.out.println("Android voice routing passed");
    }
}
