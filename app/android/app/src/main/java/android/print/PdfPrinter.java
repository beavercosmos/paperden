package android.print;

import android.os.Bundle;
import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;

/**
 * Prints into a file without asking the person anything.
 *
 * Android keeps the constructors of the two callbacks for its own package, so
 * this class has to live here.
 */
public final class PdfPrinter {
    public interface Done {
        void printed(String problem);
    }

    private PdfPrinter() {}

    public static void print(PrintDocumentAdapter pages, PrintAttributes paper, ParcelFileDescriptor file, Done done) {
        pages.onStart();
        pages.onLayout(null, paper, new CancellationSignal(), new PrintDocumentAdapter.LayoutResultCallback() {
            @Override
            public void onLayoutFinished(PrintDocumentInfo info, boolean changed) {
                pages.onWrite(new PageRange[] {PageRange.ALL_PAGES}, file, new CancellationSignal(),
                        new PrintDocumentAdapter.WriteResultCallback() {
                            @Override
                            public void onWriteFinished(PageRange[] written) {
                                pages.onFinish();
                                done.printed(written.length == 0 ? "nothing was written" : null);
                            }

                            @Override
                            public void onWriteFailed(CharSequence error) {
                                pages.onFinish();
                                done.printed("write: " + error);
                            }
                        });
            }

            @Override
            public void onLayoutFailed(CharSequence error) {
                pages.onFinish();
                done.printed("layout: " + error);
            }
        }, new Bundle());
    }
}
