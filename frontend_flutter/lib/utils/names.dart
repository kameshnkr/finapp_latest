// The backend decides the saved name: keep backend/src/utils/names.ts the same.

/// Written in capitals in account names, however they were typed.
const _banks = {
  'AU', 'BOB', 'BOI', 'CSB', 'DBS', 'DCB', 'HDFC', 'HSBC', 'ICICI', 'IDBI',
  'IDFC', 'IOB', 'KVB', 'PNB', 'RBL', 'SBI', 'TMB', 'UCO',
};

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

typedef NameHint = ({String? helper, String? error});

const NameHint noNameHint = (helper: null, error: null);

/// What to tell below a name field: that it will be saved as [name] if that
/// differs from what is [typed], or that [name] is [taken] already, perhaps by
/// something [disabled].
NameHint nameHint(
  String typed, {
  required String name,
  required Iterable<String> taken,
  Iterable<String> disabled = const [],
}) {
  bool isName(String other) => other.toLowerCase() == name.toLowerCase();
  if (taken.any(isName)) {
    return (helper: null, error: 'You already have $name');
  }
  if (disabled.any(isName)) {
    return (
      helper: null,
      error: '$name is disabled. Enable it to use it again.',
    );
  }
  return (
    helper: name == typed.trim() ? null : 'Will be saved as $name',
    error: null,
  );
}
