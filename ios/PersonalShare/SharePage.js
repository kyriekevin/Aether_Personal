// Safari preprocessing for the Personal share extension: reads only the page
// address, its title, and the text the user selected. Does not modify the page.
var PersonalSharePage = function () {};

PersonalSharePage.prototype = {
  run: function (args) {
    var selection = "";
    try {
      selection = window.getSelection ? String(window.getSelection()) : "";
    } catch (e) {}
    args.completionFunction({
      title: document.title || "",
      url: document.URL || "",
      selection: selection
    });
  },
  finalize: function (args) {}
};

var ExtensionPreprocessingJS = new PersonalSharePage();
