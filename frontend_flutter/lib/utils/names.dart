// The backend decides the saved name: keep backend/src/utils/names.ts the same.

/// Written in capitals in account names, however they were typed.
const _banks = {
  'AU', 'BOB', 'BOI', 'CSB', 'DBS', 'DCB', 'HDFC', 'HSBC', 'ICICI', 'IDBI',
  'IDFC', 'IOB', 'KVB', 'PNB', 'RBL', 'SBI', 'TMB', 'UCO',
};

/// For accounts, budgets and categories, with the word that is added.
const maxNameLength = 20;

final _account = RegExp(r'^(account|acct|acc|a/c)\.?$', caseSensitive: false);
final _hasAccount = RegExp(r'^accounts?$', caseSensitive: false);
final _budgetOrFund = RegExp(r'^(budget|fund)s?$', caseSensitive: false);

List<String> _wordsOf(String name) =>
    name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

String _capitalize(String word) => word[0].toUpperCase() + word.substring(1);

/// Any capital in a word is there on purpose.
String _formatWord(String word) =>
    word == word.toLowerCase() ? _capitalize(word) : word;

/// "my sbi a/c 2" -> "My SBI Account 2". Bank accounts get "Account" at the
/// end unless it is in the name already. Empty when nothing is typed.
String formatAccountName(String name, {required String accountType}) {
  final isBank = accountType == 'bank';
  final words = [
    for (final w in _wordsOf(name))
      if (_banks.contains(w.toUpperCase()))
        w.toUpperCase()
      else if (isBank && _account.hasMatch(w))
        'Account'
      else
        _formatWord(w),
  ];
  if (words.isNotEmpty && isBank && !words.any(_hasAccount.hasMatch)) {
    words.add('Account');
  }
  return words.join(' ');
}

/// "goa trip" -> "Goa Trip Budget", unless "Budget" or "Fund" is in the name
/// already. Empty when nothing is typed.
String formatBudgetName(String name) {
  final words = [
    for (final w in _wordsOf(name))
      _budgetOrFund.hasMatch(w) ? _capitalize(w.toLowerCase()) : _formatWord(w),
  ];
  if (words.isNotEmpty && !words.any(_budgetOrFund.hasMatch)) {
    words.add('Budget');
  }
  return words.join(' ');
}

/// [savedAs] is the name it gets, if that differs from what is typed.
typedef NameHint = ({String? savedAs, String? error});

const NameHint noNameHint = (savedAs: null, error: null);

/// Why [name] can't be used for its length, or null if it can. [added] is the
/// word in it that wasn't typed.
String? nameTooLong(String name, {String? added}) {
  if (name.length <= maxNameLength) return null;
  final including = added == null ? '' : ', including "$added"';
  return 'Use up to $maxNameLength characters$including. '
      'This has ${name.length}.';
}

/// What to tell below a name field: that it will be saved as [name] if that
/// differs from what is [typed], or that [name] is too long or [taken] already,
/// perhaps by something [disabled].
NameHint nameHint(
  String typed, {
  required String name,
  required Iterable<String> taken,
  Iterable<String> disabled = const [],
}) {
  final words = _wordsOf(name);
  final tooLong = nameTooLong(
    name,
    added: words.length > _wordsOf(typed).length ? words.last : null,
  );
  if (tooLong != null) return (savedAs: null, error: tooLong);
  bool isName(String other) => other.toLowerCase() == name.toLowerCase();
  if (taken.any(isName)) {
    return (savedAs: null, error: 'You already have $name');
  }
  if (disabled.any(isName)) {
    return (
      savedAs: null,
      error: '$name is disabled. Enable it to use it again.',
    );
  }
  return (
    savedAs: name == typed.trim() ? null : name,
    error: null,
  );
}
