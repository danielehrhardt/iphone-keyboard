package de.codext.typer;

import android.app.Activity;
import android.os.Bundle;
import android.text.InputType;
import android.view.Gravity;
import android.view.inputmethod.EditorInfo;
import android.widget.EditText;
import java.util.Locale;

/** A plain message field: autocorrect and capitals at sentence starts, as in a chat app. */
public class Field extends Activity {
    static volatile EditText field;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        EditText f = new EditText(this);
        f.setGravity(Gravity.TOP);
        f.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE | InputType.TYPE_TEXT_FLAG_AUTO_CORRECT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
        f.setImeOptions(EditorInfo.IME_FLAG_NO_EXTRACT_UI);
        f.setFitsSystemWindows(true);
        setContentView(f);
        f.requestFocus();
        field = f;
    }
}
