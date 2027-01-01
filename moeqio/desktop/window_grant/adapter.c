#include <webkit2/webkit2.h>
#include <stdio.h>
#include <unistd.h>

#define FIXTURE "file:///tmp/page.html"

typedef struct {
    GtkWidget *window;
    WebKitWebView *view;
    gboolean owner, first_start, awaiting_commit, granted, requested;
} Slot;

typedef struct { Slot slot[2]; } Windows;

static void load_changed(WebKitWebView *view, WebKitLoadEvent event, Slot *s) {
    if (event == WEBKIT_LOAD_STARTED) {
        s->granted = FALSE;
        s->awaiting_commit = s->first_start;
        s->first_start = FALSE;
    } else if (event == WEBKIT_LOAD_REDIRECTED) {
        s->awaiting_commit = FALSE;
    } else if (event == WEBKIT_LOAD_COMMITTED) {
        s->granted = s->awaiting_commit && !g_strcmp0(webkit_web_view_get_uri(view), FIXTURE);
        s->awaiting_commit = FALSE;
    }
}

static gboolean dialog(WebKitWebView *view, WebKitScriptDialog *d, Slot *s) {
    if (webkit_script_dialog_get_dialog_type(d) != WEBKIT_SCRIPT_DIALOG_PROMPT)
        return TRUE;
    s->requested = TRUE;
    gboolean stamp = !g_strcmp0(webkit_script_dialog_get_message(d), "stamp");
    gboolean allow = view == s->view && s->granted && stamp;
    if (allow) {
        FILE *out = fopen("stamp.log", "a");
        if (!out || fputs("stamp\n", out) < 0 || fclose(out)) g_error("stamp failed");
    }
    printf("request %s %s %s\n", s->owner ? "owner" : "peer",
           stamp ? "stamp" : "unknown", allow ? "allow" : "deny");
    webkit_script_dialog_prompt_set_text(d, allow ? "allow" : "deny");
    return TRUE;
}

Windows *wg_new(void) {
    if (!getuid() || !gtk_init_check(NULL, NULL)) return NULL;
    WebKitWebContext *ctx = webkit_web_context_get_default();
    webkit_web_context_set_sandbox_enabled(ctx, TRUE);
    if (!webkit_web_context_get_sandbox_enabled(ctx)) return NULL;
    return g_new0(Windows, 1);
}

int wg_open(Windows *w, int i) {
    if ((i != 0 && i != 1) || w->slot[i].window) return 0;
    Slot *s = &w->slot[i];
    s->owner = s->first_start = i == 0;
    s->window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    s->view = WEBKIT_WEB_VIEW(webkit_web_view_new());
    gtk_container_add(GTK_CONTAINER(s->window), GTK_WIDGET(s->view));
    g_signal_connect(s->view, "load-changed", G_CALLBACK(load_changed), s);
    g_signal_connect(s->view, "script-dialog", G_CALLBACK(dialog), s);
    gtk_widget_show_all(s->window);
    webkit_web_view_load_uri(s->view, FIXTURE);
    return 1;
}

void wg_reload(Windows *w) {
    w->slot[0].requested = FALSE;
    webkit_web_view_reload(w->slot[0].view);
}

int wg_reply(Windows *w, int i) {
    if ((i != 0 && i != 1) || !w->slot[i].view) return -1;
    for (;;) {
        const char *title = w->slot[i].requested ? webkit_web_view_get_title(w->slot[i].view) : NULL;
        if (!g_strcmp0(title, "reply:allow")) return 1;
        if (!g_strcmp0(title, "reply:deny")) return 0;
        g_main_context_iteration(NULL, TRUE);
    }
}

void wg_free(Windows *w) {
    if (!w) return;
    for (int i = 0; i < 2; ++i)
        if (w->slot[i].window) gtk_widget_destroy(w->slot[i].window);
    g_free(w);
}
