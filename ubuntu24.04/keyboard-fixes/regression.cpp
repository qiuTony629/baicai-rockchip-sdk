#include "logic/wordengine.h"
#include "logic/abstractlanguageplugin.h"
#include "view/abstracttexteditor.h"
#include <QCoreApplication>
#include <QElapsedTimer>
#include <QThread>
#include <QPluginLoader>
#include <QDebug>
using namespace MaliitKeyboard;
class RecordingEditor : public AbstractTextEditor {
public:
    RecordingEditor(Model::Text *text, Logic::AbstractWordEngine *engine)
        : AbstractTextEditor(EditorOptions(), text, engine) {}
    int backspaces = 0;
    QString lastPreedit;
    void sendPreeditString(const QString &text, Model::Text::PreeditFace,
                           const Replacement &) override { lastPreedit = text; }
    void sendCommitString(const QString &) override {}
    void sendKeyEvent(const QKeyEvent &event) override {
        if (event.type() == QEvent::KeyPress && event.key() == Qt::Key_Backspace)
            ++backspaces;
        // The terminal does not synchronously acknowledge changes to its
        // surrounding text. Keep the previous snapshot until key release ends.
    }
    void invokeAction(const QString &, const QKeySequence &) override {}
};

static bool backspaceCase(const QString &plugin, const QString &surrounding,
                          const QString &preedit, int expectedKeys,
                          const QString &expectedPreedit) {
    auto *text = new Model::Text;
    auto *engine = new Logic::WordEngine;
    engine->onLanguageChanged(plugin, "zh-hans");
    engine->languageFeature()->setContentType(Maliit::FreeTextContentType);
    engine->setEnabled(true);
    RecordingEditor editor(text, engine);
    editor.onHasSelectionChanged(false);
    editor.setAutoCorrectEnabled(true);
    editor.replaceAndCommitPreedit(surrounding);
    text->setSurrounding(surrounding);
    text->setSurroundingOffset(surrounding.size());
    text->setPreedit(preedit);
    Key key;
    key.setAction(Key::ActionBackspace);
    editor.onKeyPressed(key);
    editor.onKeyReleased(key);
    const bool ok = editor.backspaces == expectedKeys
        && text->preedit() == expectedPreedit;
    qInfo() << "backspace" << "surrounding=" << surrounding << "preedit=" << preedit
            << "key_presses=" << editor.backspaces << "result=" << text->preedit()
            << "PASS=" << ok;
    return ok;
}
static void pump(int ms) {
    QElapsedTimer timer; timer.start();
    while (timer.elapsed() < ms) {
        QCoreApplication::processEvents();
        QThread::msleep(1);
    }
}
int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);
    const auto args=app.arguments();
    if (args.size()!=3) return 2;
    const QString mode=args[1], plugin=args[2];
    if (!QFileInfo::exists(plugin)) return 3;
    if (mode=="backspace") {
        bool ok = backspaceCase(plugin, QString::fromUtf8("你好"), {}, 1, {});
        ok = backspaceCase(plugin, QString::fromUtf8("你好 "), {}, 1, {}) && ok;
        ok = backspaceCase(plugin, QString::fromUtf8("你好"), "nihao", 0, "niha") && ok;
        ok = backspaceCase(plugin, QString::fromUtf8("你好"), "n", 0, {}) && ok;
        return ok ? 0 : 1;
    }
    if (mode=="queue") {
        QPluginLoader loader(plugin);
        auto *p=static_cast<AbstractLanguagePlugin *>(
            qobject_cast<LanguagePluginInterface *>(loader.instance()));
        if (!p) { qCritical()<<loader.errorString(); return 3; }
        QString last; int count=0; QStringList latest;
        QObject::connect(p,&AbstractLanguagePlugin::newPredictionSuggestions,
            [&](QString word,QStringList suggestions,int) {last=word; latest=suggestions; ++count;});
        p->predict({},"n");
        p->predict({},"ni");
        p->predict({},"nihao");
        pump(500);
        const int settled=count;
        pump(200);
        const bool ok=last=="nihao" && latest.contains(QString::fromUtf8("你好")) && count==settled && count<=3;
        qInfo()<<"queue"<<"last="<<last<<"callbacks="<<count<<"PASS="<<ok;
        return ok?0:1;
    }
    Model::Text text;
    text.setPreedit("v");
    Logic::WordEngine engine;
    engine.onLanguageChanged(plugin,"zh-hans");
    engine.setEnabled(true);
    engine.setAutoCorrectEnabled(true);
    engine.setWordPredictionEnabled(true);
    engine.setSpellcheckerEnabled(false);
    QString primary;
    QObject::connect(&engine,&Logic::WordEngine::primaryCandidateChanged,[&](QString word){primary=word;});
    engine.computeCandidates(&text);
    // Invalid pinyin returns just the raw preedit. With the user candidate,
    // the list has two entries while ChineseLanguageFeatures requests index 2.
    engine.newPredictionSuggestions("v",{"v"},UpdateCandidateListStrategy::AlwaysClear);
    if(primary!="v") return 4;
    for(int i=0;i<10000;++i) {
        engine.newPredictionSuggestions("v",{"v"},UpdateCandidateListStrategy::AlwaysClear);
    }
    qInfo()<<"boundary: 10001 short candidate lists PASS";
    return 0;
}
