import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import 'package:wallet_domain/wallet_domain.dart'
    show
        baseUnitsToDecimalString,
        decimalToBaseUnits,
        parsePaymentUri,
        BroadcastFailure,
        BroadcastOutcome,
        OpenAliasMode;
import 'package:wallet_fiat/wallet_fiat.dart' show baseUnitsToFiatMinor;
import 'package:wallet_infra/wallet_infra.dart' show RequestNotSentException;
import 'package:wallet_infra/wallet_infra.dart' show StoreReview;

import 'package:skylight_wallet/l10n/app_localizations.dart';
import 'package:skylight_wallet/l10n/shared_strings.dart';
import 'package:skylight_wallet/models/app_wallet.dart';
import 'package:skylight_wallet/models/contact_model.dart';
import 'package:skylight_wallet/models/fiat_rate_model.dart';
import 'package:skylight_wallet/models/wallet_types.dart';
import 'package:skylight_wallet/screens/desktop/home_shell.dart';
import 'package:skylight_wallet/screens/scan_qr.dart';
import 'package:skylight_wallet/util/formatting.dart';
import 'package:skylight_wallet/util/logging.dart';
import 'package:skylight_wallet/util/platform.dart';
import 'package:skylight_wallet/wallet_core_glue.dart';
import 'package:skylight_wallet/widgets/ui/ui.dart';

class SendScreenArgs {
  String destinationAddress;

  /// Exact decimal text, never a double: this is a spend amount.
  String? amount;

  /// Set when the address came from a contact (e.g. Send in the address book),
  /// so Send opens showing the contact card rather than a bare address.
  final Contact? contact;

  /// The desktop back link's label: where Back returns to. Null: the wallet
  /// home ("Wallet"), where Send opens from unless the caller says otherwise.
  final String? backLabel;

  SendScreenArgs({required this.destinationAddress, this.amount, this.contact, this.backLabel});
}

class SendScreen extends StatefulWidget {
  const SendScreen({super.key});

  @override
  State<SendScreen> createState() => _SendScreenState();
}

/// Matches an OpenAlias: an FQDN, optionally written email-style
/// (`donate@example.org`, which resolves as `donate.example.org`). Monero
/// addresses are base58 and contain neither a dot nor an '@', so they are never
/// mistaken for one. Internationalized names must be entered as A-labels
/// (`xn--mnchen-3ya.example`).
final domainRegex = RegExp(
  r'^(?:[A-Za-z0-9._%+-]+@)?(?!-)[A-Za-z0-9-]{1,63}(?<!-)'
  r'(\.(?!-)[A-Za-z0-9-]{1,63}(?<!-))*'
  r'\.(?:[A-Za-z]{2,}|xn--[A-Za-z0-9-]{2,})$',
);

/// How long the address field must sit still before an alias is resolved.
const _openAliasTypingDelay = Duration(milliseconds: 600);

/// Sentinel spliced into the high-fee warning so the shared confirm-send view
/// can bold the percentage regardless of locale. Must not be a space or any
/// substring of the sentence, since the view splits on it — the sentence is
/// full of spaces, so a NUL marker is used.
const _highFeeToken = '\u0000';

class _SendScreenState extends State<SendScreen> {
  bool _isLoading = false;
  bool _isLoadingFees = false;
  final _destinationAddressController = TextEditingController(text: '');

  /// The amount, typed in XMR or fiat. Read what is spent from
  /// `_amount.baseUnits` / `_amount.coinText`, never from its field.
  late final AmountEntryController _amount;
  bool _isSweepAll = false;
  Contact? _selectedContact;
  String? _backLabel;
  List<AppFee?>? _fees; // fee per priority, estimated or from a built tx; null = none
  int _selectedPriority = 1; // 0=Low, 1=Normal, 2=High
  int _feeCalculationCounter = 0; // Track the latest fee calculation request
  String _lastFeeFetchKey = '';

  String _destinationAddressError = '';
  String _amountError = '';

  bool _formValid = false; // gates the send button
  int _openAliasResolving = 0; // >0 while OpenAlias resolution is in flight
  // The user turned OpenAlias lookups off (Settings), so say that rather than
  // "invalid".
  bool _openAliasOff = false;
  bool _didInit = false; // one-time setup guard for didChangeDependencies

  // Caches the last OpenAlias resolution + dedupes concurrent lookups so
  // re-validation (amount changes, revalidations) doesn't re-hit Tor.
  String? _resolveCacheInput;
  ResolvedOpenAlias? _resolveCacheOutput;
  Future<ResolvedOpenAlias?>? _resolveInFlight;
  String _resolveInFlightInput = '';

  @override
  void dispose() {
    _destinationAddressController.removeListener(_onAddressChanged);
    _amount.removeListener(_onAmountChanged);
    _destinationAddressController.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    // Run once. didChangeDependencies fires on every AppWallet notify (via
    // context.watch), and re-adding listeners / re-resolving OpenAlias here
    // would loop the (slow, over-Tor) resolver forever.
    if (_didInit) return;
    _didInit = true;

    _amount = AmountEntryController(
      quotes: Provider.of<FiatRateModel>(context, listen: false),
      coinSymbol: 'XMR',
      coinDecimals: _xmrDecimals,
    );
    _loadFormFromArgs();
    _destinationAddressController.addListener(_onAddressChanged);
    _amount.addListener(_onAmountChanged);
    // Validate any prefilled values (contact/QR args) so the button reflects them.
    _revalidate();
  }

  void _loadFormFromArgs() {
    final args = ModalRoute.of(context)!.settings.arguments as SendScreenArgs?;

    if (args != null) {
      _destinationAddressController.text = args.destinationAddress;
      final amount = args.amount;
      if (amount != null && amount.isNotEmpty) _amount.setCoinText(amount);
      // Same field the in-send picker sets, so the contact card renders here too.
      // Set after the text, so the listener cannot check it: check it here.
      final contact = args.contact;
      _selectedContact = contact != null && contact.ownsAddress('XMR', args.destinationAddress)
          ? contact
          : null;
      _backLabel = args.backLabel;
    }
  }

  void _pasteAddressFromClipboard() async {
    ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain);

    if (data != null) {
      _destinationAddressController.text = data.text ?? '';
    }
  }

  Future<void> _scanQrCode() async {
    final wallet = appWalletOf(context);
    final cw = xmrWallet(context);
    final i18n = AppLocalizations.of(context)!;

    // The scanner only returns a code it claims — a standard monero: payment URI
    // or a bare address — and keeps scanning on anything else, so an unexpected QR
    // never pops back to this form.
    bool accept(String text) =>
        (cw != null && parsePaymentUri(text, [cw]) != null) || wallet.isAddressValid(text);

    final result = await Navigator.pushNamed(
      context,
      '/scan_qr',
      arguments: ScanQrArgs(accept: accept, invalidMessage: i18n.shared.scanQrUnexpectedCode),
    );

    if (result == null || result is! String) return;

    // Accepted, so it parses as a monero: payment URI or is a bare address.
    final request = cw == null ? null : parsePaymentUri(result, [cw]);
    final address = request?.address ?? result;
    final amount = request?.amount;

    if (!mounted) return;
    _destinationAddressController.text = address;
    if (amount != null && amount.isNotEmpty) {
      // A payment request is denominated in XMR, so entry switches to XMR.
      _amount.setCoinText(_asExactAmount(amount));
    }
  }

  /// A scanned amount as Monero can actually express it.
  ///
  /// Text the whole way. Parsing to a double and back is what used to change
  /// the value; base units are exact, so this round trip can only drop digits
  /// finer than one piconero — and it shows the user the amount that will
  /// really be spent instead of one that gets truncated later.
  ///
  /// Unparseable input goes in the field verbatim, so the form's own validation
  /// rejects it and the user can see what was scanned.
  String _asExactAmount(String raw) {
    try {
      return baseUnitsToDecimalString(decimalToBaseUnits(raw, _xmrDecimals), _xmrDecimals);
    } on FormatException {
      return raw;
    }
  }

  void _showContactPicker() async {
    final i18n = AppLocalizations.of(context)!;
    final contactModel = Provider.of<ContactModel>(context, listen: false);

    final contact = await showContactPickerSheet<Contact>(
      context: context,
      labels: ContactPickerLabels(
        title: i18n.shared.sendPickContactTitle,
        searchHint: i18n.shared.addressBookSearchHint,
        cancel: i18n.shared.cancel,
        noContacts: i18n.shared.addressBookNoContacts,
        noResults: i18n.shared.addressBookNoSearchResults,
      ),
      headerIcon: SheetIcon(
        icon: Icons.people,
        bg: BrandColors.surfaceTinted,
        color: BrandColors.primaryDeep,
      ),
      // Skylight contacts hold a single Monero address, so every one is
      // selectable.
      search: (query) => [
        for (final c in contactModel.searchContacts(query))
          ContactPickerEntry<Contact>(
            value: c,
            name: c.name,
            addressShort: _shortenMiddle(c.addressFor('XMR') ?? '', head: 8, tail: 10),
          ),
      ],
    );

    if (contact == null || !mounted) return;
    setState(() {
      _selectedContact = contact;
      _destinationAddressController.text = contact.addressFor('XMR') ?? '';
    });
  }

  void _clearSelectedContact() {
    _destinationAddressController.text = '';

    setState(() {
      _selectedContact = null;
    });
  }

  Future<String> _resolveDestinationAddress() async {
    final unresolvedDestinationAddress = _destinationAddressController.text;

    if (domainRegex.hasMatch(unresolvedDestinationAddress)) {
      return (await _resolveDomain(unresolvedDestinationAddress))?.address ?? '';
    }
    return unresolvedDestinationAddress;
  }

  /// Resolves an OpenAlias [domain] once, caching the result and joining any
  /// in-flight lookup of the same domain so amount changes / revalidations
  /// don't re-hit the (slow, over-Tor) resolver. Drives `_openAliasResolving`.
  Future<ResolvedOpenAlias?> _resolveDomain(String domain) async {
    _openAliasOff = await OpenAliasMode.load() == OpenAliasMode.disabled;
    if (_openAliasOff || !mounted) return null;
    if (domain == _resolveCacheInput) return _resolveCacheOutput;
    if (_resolveInFlight != null && domain == _resolveInFlightInput) {
      return _resolveInFlight!;
    }

    final wallet = appWalletOf(context);
    if (mounted) setState(() => _openAliasResolving++);

    try {
      // Wait for the field to settle first. It revalidates on every keystroke
      // and a half-typed domain ("privacyguides.magicgra") matches the alias
      // pattern too, so without this one alias would cost a round of Tor
      // lookups per character. If the user typed on, the newer text has its own
      // call and this one is abandoned.
      await Future.delayed(_openAliasTypingDelay);
      if (!mounted || _destinationAddressController.text != domain) return null;

      // Someone may have resolved this exact alias while we were settling.
      if (domain == _resolveCacheInput) return _resolveCacheOutput;
      if (_resolveInFlight != null && domain == _resolveInFlightInput) {
        return await _resolveInFlight!;
      }

      // Only a real lookup is published as in-flight, so joining one always
      // yields a real answer rather than an abandoned attempt.
      final future = wallet.resolveOpenAlias(domain);
      _resolveInFlight = future;
      _resolveInFlightInput = domain;

      try {
        final resolved = await future;
        _resolveCacheInput = domain;
        _resolveCacheOutput = resolved;
        return resolved;
      } finally {
        if (identical(_resolveInFlight, future)) {
          _resolveInFlight = null;
          _resolveInFlightInput = '';
        }
      }
    } finally {
      if (mounted) setState(() => _openAliasResolving--);
    }
  }

  Future<bool> _validateForm({bool setErrors = true}) async {
    final unresolvedDestinationAddress = _destinationAddressController.text;

    if (_amount.baseUnits == BigInt.zero) {
      return false;
    }

    final wallet = appWalletOf(context);
    final i18n = AppLocalizations.of(context)!;

    if (domainRegex.hasMatch(unresolvedDestinationAddress)) {
      // OpenAlias: cached + deduped; the counter gates the send button while
      // a lookup is in flight.
      final resolved = await _resolveDomain(unresolvedDestinationAddress);
      if (!mounted) return false;
      if (resolved == null) {
        if (setErrors) {
          setState(() {
            _destinationAddressError = _openAliasOff
                ? i18n.shared.sendOpenAliasDisabledError
                : i18n.shared.sendOpenAliasResolveError;
          });
        }
        return false;
      }
    } else if (!wallet.isAddressValid(unresolvedDestinationAddress)) {
      if (setErrors) {
        setState(() {
          _destinationAddressError = i18n.sendInvalidAddressError;
        });
      }
      return false;
    }

    if (_amount.baseUnits > (wallet.unlockedBalanceBaseUnits ?? BigInt.zero)) {
      if (setErrors) {
        setState(() {
          _amountError = i18n.shared.sendInsufficientBalanceError;
        });
        return false;
      }
    }

    return true;
  }

  Future<void> _calculateFees() async {
    final feeFetchKey = '${_destinationAddressController.text}-${_amount.coinText}';

    if (feeFetchKey == _lastFeeFetchKey) {
      return;
    }

    _lastFeeFetchKey = feeFetchKey;

    final i18n = AppLocalizations.of(context)!;
    final wallet = appWalletOf(context);

    // Increment counter to mark this as the latest request
    _feeCalculationCounter++;
    final currentRequest = _feeCalculationCounter;

    setState(() {
      _isLoadingFees = true;
      _fees = null;
    });

    final destinationAddress = await _resolveDestinationAddress();
    final amountText = _amount.coinText;

    try {
      // Sequential: estimateFee builds the tx when no estimate comes back (a
      // sweep, or some states), and the builds share one wallet2.
      final fees = <AppFee?>[];
      for (var priority = 1; priority <= 3; priority++) {
        if (currentRequest != _feeCalculationCounter) return;
        fees.add(
          await wallet.estimateFee(
            destinationAddress,
            amountText,
            priority: priority,
            isSweepAll: _isSweepAll,
          ),
        );
      }

      // Only update state if this is still the latest request
      if (currentRequest == _feeCalculationCounter && mounted) {
        setState(() {
          _fees = fees;
          _isLoadingFees = false;

          // If there is not enough balance for the selected priority,
          // find the highest priority the user can pay for and select it
          if (_fees?[_selectedPriority] == null) {
            for (int i = _selectedPriority; i >= 0; i--) {
              if (_fees?[i] != null) {
                _selectedPriority = i;
                break;
              }
            }
          }
        });
      }
    } catch (error) {
      // Let the same address+amount be asked again. The key is claimed before
      // the work starts, so without this a single failure pins the fee at '—'
      // for that pair forever: every later revalidation matches the key and
      // returns early, and only editing the address or amount can clear it.
      _lastFeeFetchKey = '';

      // Only update state if this is still the latest request
      if (currentRequest == _feeCalculationCounter && mounted) {
        setState(() {
          _isLoadingFees = false;
        });

        showBrandToast(context, i18n.shared.sendFailedToGetFeesError);
      }
    }
  }

  Future<void> _send() async {
    final wallet = appWalletOf(context);
    final i18n = AppLocalizations.of(context)!;

    setState(() {
      _isLoading = true;
      _destinationAddressError = '';
      _amountError = '';
    });

    final isValid = await _validateForm();
    if (!mounted) return;

    if (!isValid) {
      setState(() {
        _isLoading = false;
      });
      return;
    }

    final destinationAddressUnresolved = _destinationAddressController.text;
    // Read with the text: the form can change while the tx is being built.
    final contact = _selectedContact;
    String destinationAddress = '';
    String? destinationOpenAlias;
    String? destinationOpenAliasName;

    // Resolve openalias if it is a domain. Validation above already resolved
    // it, so this comes back from the cache rather than hitting Tor again.
    if (domainRegex.hasMatch(destinationAddressUnresolved)) {
      final resolved = await _resolveDomain(destinationAddressUnresolved);
      if (!mounted) return;

      if (resolved == null) {
        setState(() {
          _isLoading = false;
          _destinationAddressError = _openAliasOff
              ? i18n.shared.sendOpenAliasDisabledError
              : i18n.shared.sendOpenAliasResolveError;
        });
        return;
      }

      destinationAddress = resolved.address;
      destinationOpenAlias = destinationAddressUnresolved;
      destinationOpenAliasName = resolved.recipientName;
    } else {
      destinationAddress = destinationAddressUnresolved;
    }

    try {
      // Build the real transaction for the selected priority (fees shown on the
      // screen are estimates, not tx objects, so always construct here).
      final tx = await wallet.createTx(
        destinationAddress,
        _amount.coinText,
        _isSweepAll,
        priority: _selectedPriority + 1,
      );

      setState(() {
        _isLoading = false;
      });

      if (mounted) {
        await _openConfirmSheet(
          tx: tx,
          destinationAddress: destinationAddress,
          destinationOpenAlias: destinationOpenAlias,
          destinationOpenAliasName: destinationOpenAliasName,
          // The sheet shows the name only if the tx pays this address.
          contactName: contact?.name,
          contactAddress: contact?.addressFor('XMR'),
        );
      }
    } catch (error) {
      if (!mounted) return;
      if (error.toString().contains('Unlocked funds too low')) {
        // Display-only: picks which of two error messages to show, so the
        // imprecision of a double cannot reach an amount anyone spends.
        final approxAmount = double.tryParse(_amount.coinText) ?? 0;
        if (wallet.unlockedBalance! > approxAmount) {
          setState(() {
            _amountError = i18n.shared.sendInsufficientBalanceToCoverFeeError;
          });
        } else {
          setState(() {
            _amountError = i18n.shared.sendInsufficientBalanceError;
          });
        }
      } else {
        setState(() {
          _isLoading = false;
        });
        await showTxBuildFailure(context, i18n.shared, error);
        if (!mounted) return;
        if (isAboutRefusedPayment(error)) {
          // Read now, so the wallet builds again; the fee as well, which Max has
          // from a build that stopped too.
          _lastFeeFetchKey = '';
          unawaited(_revalidate());
        }
      }
    }

    if (!mounted) return;
    setState(() {
      _isLoading = false;
    });
  }

  /// The confirm sheet's fiat for [tx]'s amount: the figure the user typed,
  /// when they typed one and it is what [tx] sends; otherwise the coin amount
  /// at the current rate.
  String? _confirmAmountFiat(AppPendingTx tx, FiatQuote? quote) {
    if (quote == null) return null;
    final typed =
        _amount.unit == AmountUnit.fiat && !_isSweepAll && tx.amountBaseUnits == _amount.baseUnits;
    final minor =
        (typed ? _amount.fiatMinorUnits : null) ??
        baseUnitsToFiatMinor(
          tx.amountBaseUnits,
          quote.rate,
          coinDecimals: _xmrDecimals,
          fiatDecimals: quote.currency.decimals,
        );
    return formatFiat(minor.toDouble() / math.pow(10, quote.currency.decimals), quote.currency);
  }

  /// Opens the shared confirm-send bottom sheet, committing on confirm and,
  /// on success, routing to the wallet home with the success toast (matching
  /// the retired full-screen confirm route).
  Future<void> _openConfirmSheet({
    required AppPendingTx tx,
    required String destinationAddress,
    String? destinationOpenAlias,
    String? destinationOpenAliasName,
    String? contactName,
    String? contactAddress,
  }) async {
    final i18n = AppLocalizations.of(context)!;
    final quote = Provider.of<FiatRateModel>(context, listen: false).quoteFor('XMR');
    final feeFiat = quote != null ? tx.fee * quote.rate : null;

    // Monero fee is same-currency, so compare directly. Warn when it's ≥10% of
    // the amount (mirrors Spice's confirm-send high-fee guard).
    final feeRatio = tx.amount > 0 ? tx.fee / tx.amount : null;
    final showHighFeeWarning = feeRatio != null && feeRatio > 0.10;

    var unresolved = false;
    var connectionFailed = false;

    final committed = await showConfirmSendSheet(
      context: context,
      labels: ConfirmSendLabels(
        title: i18n.shared.confirmSendTitle,
        description: i18n.shared.confirmSendDescription,
        amount: i18n.shared.amount,
        networkFee: i18n.shared.networkFee,
        address: i18n.shared.address,
        send: i18n.shared.sendSendButton,
        cancel: i18n.shared.cancel,
      ),
      coinSymbol: 'XMR',
      // Every digit, straight from base units: the confirm sheet never rounds.
      amountText: formatExactAmount(tx.amountBaseUnits, _xmrDecimals, symbol: 'XMR'),
      amountFiat: _confirmAmountFiat(tx, quote),
      feeText: formatExactAmount(tx.feeBaseUnits, _xmrDecimals, symbol: 'XMR'),
      feeFiat: feeFiat != null ? formatFiat(feeFiat, quote!.currency) : null,
      address: destinationAddress,
      openAlias: destinationOpenAlias,
      openAliasName: destinationOpenAliasName,
      contactName: contactName,
      contactAddress: contactAddress,
      showHighFeeWarning: showHighFeeWarning,
      highFeeWarning: showHighFeeWarning
          ? i18n.shared.confirmSendHighFeeWarning(_highFeeToken)
          : null,
      highFeeToken: _highFeeToken,
      highFeePercent: showHighFeeWarning ? '${(feeRatio * 100).round()}%' : null,
      onConfirm: () {
        // The form too, until the sheet has said how it ended: were the sheet
        // to go meanwhile, its Send must not be there for a second payment.
        if (mounted) setState(() => _isLoading = true);
        return _commitTx(
          tx,
          destinationAddress,
          onUnresolved: () => unresolved = true,
          onConnectionFailed: () => connectionFailed = true,
        );
      },
    );

    // Nothing sent: toast already shown, stay on the form.
    if (connectionFailed) return;

    if (unresolved) {
      // Recorded as unresolved: warn rather than claim success, then route home.
      if (mounted) await _showUnresolvedSendSheet();
      if (mounted) {
        Navigator.pushNamed(context, '/wallet_home', arguments: {'showTxSuccessToast': false});
      }
      return;
    }
    if (committed == true) {
      // The send went through: ask for a store review on a later launch.
      unawaited(StoreReview.markEligible());
    }
    if (committed == true && mounted) {
      Navigator.pushNamed(context, '/wallet_home', arguments: {'showTxSuccessToast': true});
    }
  }

  /// Warns that a send was never confirmed (may or may not be in the network).
  Future<void> _showUnresolvedSendSheet() {
    final i18n = AppLocalizations.of(context)!;
    return showBrandSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Padding(
          padding: isDesktopModal ? EdgeInsets.zero : const EdgeInsets.fromLTRB(22, 8, 22, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SheetHandle(),
              Row(
                children: [
                  SheetIcon(
                    icon: Icons.warning_rounded,
                    bg: BrandColors.warningBg,
                    color: BrandColors.warning,
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Semantics(
                      header: true,
                      namesRoute: true,
                      child: Text(i18n.shared.warning, style: BrandText.sheetTitle),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              Text(
                i18n.shared.txDetailsUnknownStatus,
                style: BrandText.bodyMuted.copyWith(fontSize: 13, height: 1.5),
              ),
              const SizedBox(height: 18),
              BrandButton(label: i18n.shared.close, onPressed: () => Navigator.pop(sheetContext)),
            ],
          ),
        ),
      ),
    );
  }

  /// Commits the tx. Surfaces errors as toasts; rethrows to keep the sheet open,
  /// except unknown ([onUnresolved]) and not-sent ([onConnectionFailed]) which
  /// close it.
  Future<void> _commitTx(
    AppPendingTx tx,
    String destinationAddress, {
    required void Function() onUnresolved,
    required void Function() onConnectionFailed,
  }) async {
    final i18n = AppLocalizations.of(context)!;
    final wallet = appWalletOf(context);

    try {
      await wallet.commitTx(tx, destinationAddress);
    } on BroadcastFailure catch (failure) {
      if (failure.outcome == BroadcastOutcome.unknown) {
        onUnresolved();
        return;
      }
      if (mounted) showBrandToast(context, i18n.shared.unknownError);
      rethrow;
    } on RequestNotSentException {
      // Nothing was sent: show a connectivity error and close the sheet.
      if (mounted) showBrandToast(context, i18n.shared.sendNoConnectionError);
      onConnectionFailed();
      return;
    } on FormatException catch (error) {
      // A definite rejection: nothing moved, and the message carries the
      // daemon's reason (node mode, and LWS servers that send it).
      if (mounted) {
        showBrandToast(context, error.message);
      }
      rethrow;
    } catch (error) {
      log(LogLevel.error, error.toString());
      if (mounted) {
        showBrandToast(context, i18n.shared.unknownError);
      }
      rethrow;
    }
  }

  void _setBalanceAsSendAmount() {
    final wallet = appWalletOf(context);
    // From base units, not from the display double: Max fills a field that is
    // about to be spent, and a balance over ~9007 XMR does not survive a double
    // intact. Sweep-all normally makes the amount moot, but editing the field
    // clears that flag and the number becomes the real amount.
    final units = wallet.unlockedBalanceBaseUnits;
    if (units == null) {
      _amount.clear();
    } else {
      _amount.setMax(units);
    }

    setState(() {
      _isSweepAll = true;
    });
  }

  void _setPriority(int priority) {
    if (priority == _selectedPriority) return;
    setState(() => _selectedPriority = priority);
  }

  /// Re-runs validation (without surfacing errors) and updates the send-button
  /// gate. Kicks off fee calculation when the form is valid.
  Future<void> _revalidate() async {
    final valid = await _validateForm(setErrors: false);
    if (mounted) setState(() => _formValid = valid);
    if (valid) _calculateFees();
  }

  Future<void> _onAddressChanged() async {
    // Anything but the contact's own address in the field (Paste on desktop,
    // where the pill stays beside the contact card) ends the contact: the card
    // turns back into the address field, and no name reaches the confirm sheet.
    final contact = _selectedContact;
    if (contact != null && !contact.ownsAddress('XMR', _destinationAddressController.text)) {
      setState(() => _selectedContact = null);
    }

    // Setting text also clears a stale inline error so a corrected address
    // doesn't keep showing the old warning.
    if (_destinationAddressError.isNotEmpty) {
      setState(() => _destinationAddressError = '');
    }
    await _revalidate();
  }

  Future<void> _onAmountChanged() async {
    final wallet = appWalletOf(context);
    // Base units for the same reason as in `_validateForm`: `==` between two
    // differently-rounded doubles decided whether this is a sweep.
    final isFullBalance = _amount.baseUnits == wallet.unlockedBalanceBaseUnits;

    if (isFullBalance && !_isSweepAll) {
      setState(() {
        _isSweepAll = true;
      });
    }

    if (!isFullBalance && _isSweepAll) {
      setState(() {
        _isSweepAll = false;
      });
    }

    if (_amountError.isNotEmpty) {
      setState(() => _amountError = '');
    }
    await _revalidate();
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppLocalizations.of(context)!;
    final wallet = appWalletOf(context, listen: true);
    final quote = context.watch<FiatRateModel>().quoteFor('XMR');
    // Every digit: what the user can send, never rounded.
    final available = formatExactAmount(
      wallet.unlockedBalanceBaseUnits ?? BigInt.zero,
      _xmrDecimals,
    );
    final xmr = xmrWallet(context);

    if (isDesktop) {
      return DesktopShell(
        active: DesktopNav.home,
        child: _desktopBody(context, i18n, quote, available),
      );
    }

    return SendView(
      labels: SendLabels(
        title: i18n.shared.sendTitle,
        toLabel: i18n.shared.sendToLabel,
        amount: i18n.shared.amount,
        priorityHeading: i18n.shared.sendPriorityHeading,
        networkFee: i18n.shared.sendNetworkFee,
        sendButton: i18n.shared.sendSendButton,
        cancel: i18n.shared.cancel,
        pasteButton: i18n.shared.sendPasteButton,
        scanButton: i18n.shared.sendScanButton,
        contactsButton: i18n.shared.sendContactsButton,
        maxButton: i18n.shared.sendMaxButton,
        addressHint: i18n.shared.address,
        priorityLabels: [
          i18n.shared.sendPriorityLow,
          i18n.shared.sendPriorityNormal,
          i18n.shared.sendPriorityHigh,
        ],
        switchUnit: i18n.shared.sendSwitchUnit,
      ),
      onBack: () => Navigator.of(context).pop(),
      addressController: _destinationAddressController,
      addressError: _destinationAddressError,
      openAliasResolving: _openAliasResolving > 0,
      onPaste: _pasteAddressFromClipboard,
      onScan: _scanQrCode,
      onPickContact: _showContactPicker,
      contactName: _selectedContact?.name,
      contactAddressShort: _selectedContact != null
          ? _shortenMiddle(_destinationAddressController.text, head: 8, tail: 10)
          : null,
      onClearContact: _clearSelectedContact,
      amount: _amount,
      amountError: _amountError,
      onMax: _setBalanceAsSendAmount,
      availableText: '$available ${i18n.shared.sendAvailableSuffix}',
      availableLeading: xmr != null
          ? CoinMark(coinSymbol: xmr.coinSymbol, iconAsset: xmr.iconAsset, size: 16)
          : const SizedBox(width: 16, height: 16),
      onAvailableTap: _setBalanceAsSendAmount,
      selectedPriority: _selectedPriority,
      onSelectPriority: _setPriority,
      feeValue: _feeValue(quote),
      onCancel: () => Navigator.pop(context),
      onSend: (_formValid && _openAliasResolving == 0 && !_isLoading) ? _send : null,
      sendLoading: _isLoading,
    );
  }

  // ----- Desktop two-column form (Monero-only: no from-card / asset picker) -----

  Widget _desktopBody(
    BuildContext context,
    AppLocalizations i18n,
    FiatQuote? quote,
    String available,
  ) {
    final canSend = _formValid && _openAliasResolving == 0 && !_isLoading;
    return ListView(
      padding: const EdgeInsets.fromLTRB(44, 30, 44, 36),
      children: [
        DesktopBackLink(
          label: _backLabel ?? i18n.navigationBarWallet,
          onTap: () => Navigator.pop(context),
        ),
        const SizedBox(height: 16),
        Semantics(
          header: true,
          namesRoute: true,
          child: Text(i18n.shared.sendTitle, style: desktopTitleStyle),
        ),
        const SizedBox(height: 24),
        _sendForm(context, i18n, quote, available, canSend),
      ],
    );
  }

  Widget _sendForm(
    BuildContext context,
    AppLocalizations i18n,
    FiatQuote? quote,
    String available,
    bool canSend,
  ) {
    final formColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _dField(i18n.shared.sendToLabel, _dToCard(i18n)),
        if (_destinationAddressError.isNotEmpty) _dError(_destinationAddressError),
        const SizedBox(height: 16),
        _dField(i18n.shared.amount, _dAmountCard(i18n, available)),
        if (_amountError.isNotEmpty) _dError(_amountError),
      ],
    );
    final sideColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _dField(
          i18n.shared.sendPriorityHeading,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BrandSegmented(
                labels: [
                  i18n.shared.sendPriorityLow,
                  i18n.shared.sendPriorityNormal,
                  i18n.shared.sendPriorityHigh,
                ],
                selectedIndex: _selectedPriority,
                onSelect: _setPriority,
              ),
              const SizedBox(height: 12),
              MergeSemantics(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      i18n.shared.sendNetworkFee,
                      style: TextStyle(
                        fontFamily: 'Ubuntu',
                        fontSize: 12.5,
                        color: BrandColors.inkMuted,
                      ),
                    ),
                    _feeValue(quote),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        BrandButton(
          label: i18n.shared.sendSendButton,
          loading: _isLoading,
          onPressed: canSend ? _send : null,
        ),
        const SizedBox(height: 9),
        BrandButton.ghost(label: i18n.shared.cancel, onPressed: () => Navigator.pop(context)),
        const SizedBox(height: 16),
        Text(
          i18n.sendIrreversibleNote,
          style: TextStyle(
            fontFamily: 'Ubuntu',
            fontSize: 12,
            height: 1.6,
            color: BrandColors.inkMuted,
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        // Two columns only when the form + fixed side column both fit; below
        // that, stack them into a single column.
        const twoColMinWidth = 640.0;
        if (constraints.maxWidth < twoColMinWidth) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [formColumn, const SizedBox(height: 24), sideColumn],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: formColumn),
            const SizedBox(width: 28),
            SizedBox(width: 316, child: sideColumn),
          ],
        );
      },
    );
  }

  Widget _dField(String caption, Widget child) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(
        alignment: Alignment.centerLeft,
        // Read as written: shown upper-cased, a short word ("To") can be spelled
        // out letter by letter.
        child: Semantics(
          label: caption,
          child: ExcludeSemantics(child: Text(caption.toUpperCase(), style: BrandText.section)),
        ),
      ),
      const SizedBox(height: 8),
      child,
    ],
  );

  Widget _dError(String text) => Padding(
    padding: const EdgeInsets.only(top: 8, left: 2),
    child: Semantics(
      container: true,
      liveRegion: true,
      child: Text(text, style: BrandText.caption.copyWith(color: BrandColors.error)),
    ),
  );

  Widget _dCard({required Widget child}) => Container(
    decoration: BoxDecoration(
      color: BrandColors.card,
      border: Border.all(color: BrandColors.border),
      borderRadius: BorderRadius.circular(16),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
    child: child,
  );

  Widget _dToCard(AppLocalizations i18n) {
    final contact = _selectedContact;
    return _dCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (contact != null)
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        contact.name,
                        style: TextStyle(
                          fontFamily: 'Ubuntu',
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: BrandColors.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Semantics(
                        label: spokenShortAddress(
                          i18n,
                          _destinationAddressController.text,
                          head: 10,
                          tail: 12,
                        ),
                        excludeSemantics: true,
                        child: Text(
                          _shortenMiddle(_destinationAddressController.text, head: 10, tail: 12),
                          style: TextStyle(
                            fontFamily: 'Ubuntu Mono',
                            fontSize: 12,
                            color: BrandColors.inkMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(
                    Icons.close,
                    size: 18,
                    color: BrandColors.inkMuted,
                    semanticLabel: i18n.shared.a11yClear,
                  ),
                  onPressed: _clearSelectedContact,
                ),
              ],
            )
          else
            Semantics(
              label: i18n.shared.sendToLabel,
              child: TextField(
                controller: _destinationAddressController,
                minLines: 1,
                maxLines: 2,
                style: TextStyle(
                  fontFamily: 'Ubuntu Mono',
                  fontSize: 13.5,
                  height: 1.6,
                  color: BrandColors.ink,
                ),
                decoration: InputDecoration.collapsed(
                  hintText: i18n.shared.address,
                  hintStyle: TextStyle(
                    fontFamily: 'Ubuntu Mono',
                    fontSize: 13.5,
                    height: 1.6,
                    color: BrandColors.inkFaint,
                  ),
                ),
              ),
            ),
          const SizedBox(height: 14),
          Row(
            children: [
              _dPill(Icons.content_paste, i18n.shared.sendPasteButton, _pasteAddressFromClipboard),
              const SizedBox(width: 8),
              _dPill(Icons.people_outline, i18n.shared.sendContactsButton, _showContactPicker),
            ],
          ),
        ],
      ),
    );
  }

  Widget _dAmountCard(AppLocalizations i18n, String available) {
    return _dCard(
      child: ListenableBuilder(
        listenable: _amount,
        builder: (_, _) => SendAmountCard(
          amount: _amount,
          maxLabel: i18n.shared.sendMaxButton,
          switchUnitLabel: i18n.shared.sendSwitchUnit,
          onMax: _setBalanceAsSendAmount,
          availableText: '$available ${i18n.shared.sendAvailableSuffix}',
          onAvailableTap: _setBalanceAsSendAmount,
        ),
      ),
    );
  }

  Widget _dPill(IconData icon, String label, VoidCallback onTap) => Semantics(
    container: true,
    button: true,
    child: Material(
      color: BrandColors.surfaceSunken,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        mouseCursor: WidgetStateMouseCursor.clickable,
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: BrandColors.primaryDeep),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontFamily: 'Ubuntu',
                  fontSize: 12.5,
                  height: 1,
                  fontWeight: FontWeight.w500,
                  color: BrandColors.primaryDeep,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _feeValue(FiatQuote? quote) {
    final fee = (_fees != null && _fees!.length > _selectedPriority)
        ? _fees![_selectedPriority]
        : null;
    if (_isLoadingFees) {
      return SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: BrandColors.primary,
          semanticsLabel: AppLocalizations.of(context)!.shared.a11yLoading,
        ),
      );
    }
    if (fee == null) {
      return Text(
        '—',
        style: TextStyle(fontFamily: 'Ubuntu Mono', fontSize: 12, color: BrandColors.inkMuted),
      );
    }
    final feeXmr = doubleAmountFromInt(fee.piconero);
    final fiat = quote != null ? formatFiat(feeXmr * quote.rate, quote.currency) : null;
    final feeFiat = fiat != null ? ' · $fiat' : '';
    // An estimate keeps its "~" and 5 decimals; the fee of a transaction
    // already built (a Max send) is exact, so it shows every digit.
    final feeText = fee.isEstimate
        ? '~${userNumber(feeXmr.toStringAsFixed(5))}'
        : formatExactAmount(BigInt.from(fee.piconero), _xmrDecimals);
    final feeSpoken = fee.isEstimate
        ? userNumber(feeXmr.toStringAsFixed(5))
        : formatExactAmount(BigInt.from(fee.piconero), _xmrDecimals);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SvgPicture.asset(
          'assets/icons/monero.svg',
          width: 13,
          height: 13,
          excludeFromSemantics: true,
        ),
        const SizedBox(width: 5),
        Text(
          '$feeText$feeFiat',
          // Spoken without the "~" and "·" marks.
          semanticsLabel: '$feeSpoken XMR${fiat != null ? ', $fiat' : ''}',
          style: TextStyle(fontFamily: 'Ubuntu Mono', fontSize: 12, color: BrandColors.inkMuted),
        ),
      ],
    );
  }
}

/// Monero's decimal places. Matches the adapter's own constant; kept local so
/// this file does not reach into the adapter's privates.
const _xmrDecimals = 12;

/// `abcd…wxyz`: keeps [head] leading and [tail] trailing chars of a long
/// address, eliding the middle. Returns the string unchanged when short.
String _shortenMiddle(String value, {required int head, required int tail}) {
  if (value.length <= head + tail + 1) return value;
  return '${value.substring(0, head)}…${value.substring(value.length - tail)}';
}
