import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'package:skylight_wallet/l10n/app_localizations.dart';
import 'package:skylight_wallet/l10n/shared_strings.dart';
import 'package:skylight_wallet/models/contact_model.dart';
import 'package:skylight_wallet/screens/desktop/home_shell.dart';
import 'package:skylight_wallet/screens/send.dart';
import 'package:skylight_wallet/util/platform.dart';
import 'package:skylight_wallet/util/secure_clipboard.dart';
import 'package:skylight_wallet/wallet_core_glue.dart';
import 'package:skylight_wallet/widgets/ui/ui.dart';
import 'package:skylight_wallet/widgets/wallet_navigation_bar.dart';

class AddressBookScreen extends StatefulWidget {
  const AddressBookScreen({super.key});

  @override
  State<AddressBookScreen> createState() => _AddressBookScreenState();
}

/// The address this screen shows for [contact].
///
/// The shared address book holds one address per chain. Skylight is Monero-only
/// today, so it renders that entry; when Serai swaps add other chains this is
/// the single place that has to learn about them.
String _xmrAddress(Contact contact) => contact.addressFor('XMR') ?? '';

class _AddressBookScreenState extends State<AddressBookScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String? _expandedId;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _showAddContactDialog() => _showContactSheet(null);

  void _showEditContactDialog(Contact contact) => _showContactSheet(contact);

  void _showContactSheet(Contact? contact) {
    showBrandSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => _ContactSheet(contact: contact),
    );
  }

  void _showDeleteContactDialog(Contact contact) {
    final i18n = AppLocalizations.of(context)!;
    showConfirmSheet(
      context: context,
      icon: Icons.delete_outline,
      iconBg: BrandColors.errorBg,
      iconColor: BrandColors.error,
      title: i18n.shared.addressBookDeleteContact,
      body: i18n.shared.addressBookDeleteContactConfirmation(contact.name),
      confirmLabel: i18n.shared.addressBookDeleteContact,
      cancelLabel: i18n.shared.cancel,
      onConfirm: () {
        if (mounted) {
          Provider.of<ContactModel>(context, listen: false).deleteContact(contact.id);
        }
      },
    );
  }

  /// The searchable contact list, shared by the mobile and desktop layouts; the
  /// caller supplies the list padding for its gutters.
  Widget _contactsList(EdgeInsets padding) {
    return Consumer<ContactModel>(
      builder: (context, contactModel, child) {
        final contacts = contactModel.searchContacts(_searchQuery);
        if (contacts.isEmpty) return _EmptyState(searching: _searchQuery.isNotEmpty);
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: padding,
              // One box around them all, and only the rows on screen built.
              sliver: DecoratedSliver(
                decoration: BoxDecoration(
                  color: BrandColors.card,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: BrandColors.border),
                ),
                sliver: SliverPadding(
                  padding: const EdgeInsets.all(1),
                  sliver: SliverList.separated(
                    itemCount: contacts.length,
                    // Between two contacts, and nowhere inside an open one.
                    separatorBuilder: (_, _) => const ListHairline(),
                    itemBuilder: (context, index) {
                      final contact = contacts[index];
                      final expanded = contact.id == _expandedId;
                      return _ContactRow(
                        contact: contact,
                        expanded: expanded,
                        onToggle: () => setState(() => _expandedId = expanded ? null : contact.id),
                        onEdit: () => _showEditContactDialog(contact),
                        onDelete: () => _showDeleteContactDialog(contact),
                        isFirst: index == 0,
                        isLast: index == contacts.length - 1,
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppLocalizations.of(context)!;

    if (isDesktop) {
      return DesktopShell(
        active: DesktopNav.addressBook,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(44, 30, 44, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          header: true,
                          namesRoute: true,
                          child: Text(i18n.shared.addressBookTitle, style: desktopTitleStyle),
                        ),
                      ),
                      BrandButton.secondary(
                        toolbar: true,
                        label: i18n.shared.addressBookAddContact,
                        icon: Icons.add,
                        expand: false,
                        onPressed: _showAddContactDialog,
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  _SearchField(
                    controller: _searchController,
                    onChanged: (q) => setState(() => _searchQuery = q),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(child: _contactsList(const EdgeInsets.fromLTRB(44, 12, 44, 36))),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: BrandColors.paper,
      bottomNavigationBar: const WalletNavigationBar(selectedIndex: 2),
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: BrandScreenHeader(
                    center: Text(
                      i18n.shared.addressBookTitle,
                      style: BrandText.appBar.copyWith(fontSize: 16),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: _SearchField(
                          controller: _searchController,
                          onChanged: (q) => setState(() => _searchQuery = q),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Tappable(
                        behavior: HitTestBehavior.opaque,
                        onTap: _showAddContactDialog,
                        semanticLabel: i18n.shared.addressBookAddContact,
                        focusRadius: BorderRadius.circular(BrandRadii.field),
                        child: Container(
                          width: 52,
                          height: 52,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: BrandColors.primary,
                            borderRadius: BorderRadius.circular(BrandRadii.field),
                          ),
                          child: const Icon(Icons.add, size: 24, color: BrandColors.onPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(child: _contactsList(const EdgeInsets.fromLTRB(16, 12, 16, 24))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  const _SearchField({required this.controller, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final i18n = AppLocalizations.of(context)!;
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: BrandColors.card,
        border: Border.all(color: BrandColors.border),
        borderRadius: BorderRadius.circular(BrandRadii.field),
      ),
      child: Row(
        children: [
          Icon(Icons.search, size: 20, color: BrandColors.inkFaint),
          const SizedBox(width: 10),
          Expanded(
            // Named for screen readers: the placeholder goes once text is typed.
            child: Semantics(
              label: i18n.shared.a11ySearch,
              child: TextField(
                controller: controller,
                onChanged: onChanged,
                textInputAction: TextInputAction.search,
                style: TextStyle(fontSize: 14, color: BrandColors.ink),
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: i18n.shared.addressBookSearchHint,
                  hintStyle: TextStyle(fontSize: 14, color: BrandColors.inkFaint),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final bool searching;
  const _EmptyState({required this.searching});

  @override
  Widget build(BuildContext context) {
    final i18n = AppLocalizations.of(context)!;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.people_outline, size: 56, color: BrandColors.inkDisabled),
            const SizedBox(height: 16),
            Text(
              searching
                  ? i18n.shared.addressBookNoSearchResults
                  : i18n.shared.addressBookNoContacts,
              textAlign: TextAlign.center,
              style: BrandText.body,
            ),
            if (!searching) ...[
              const SizedBox(height: 6),
              Text(
                i18n.shared.addressBookNoContactsDescription,
                textAlign: TextAlign.center,
                style: BrandText.bodyMuted,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One contact in the box: the tile, the name and the short address; tapped, it
/// opens in place, with copy and send for the address, and edit and delete.
class _ContactRow extends StatelessWidget {
  final Contact contact;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final bool isFirst;
  final bool isLast;

  const _ContactRow({
    required this.contact,
    required this.expanded,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
    required this.isFirst,
    required this.isLast,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppLocalizations.of(context)!;
    final address = _xmrAddress(contact);
    // The box's own corners, for the ink of its first and last row.
    const round = Radius.circular(15);
    final corners = BorderRadius.vertical(
      top: isFirst ? round : Radius.zero,
      bottom: isLast && !expanded ? round : Radius.zero,
    );

    final head = Semantics(
      container: true,
      button: true,
      expanded: expanded,
      child: InkWell(
        onTap: onToggle,
        borderRadius: corners,
        child: Padding(
          // Open, half of the 22 between it and the address below.
          padding: EdgeInsets.fromLTRB(15, expanded ? 15 : 14, 15, expanded ? 11 : 14),
          child: Row(
            children: [
              ContactTile(name: contact.name),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      contact.name,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: BrandColors.ink,
                      ),
                    ),
                    if (!expanded) ...[
                      const SizedBox(height: 4),
                      Text(
                        shortAddress(address),
                        semanticsLabel: shortAddressSpoken(address, i18n.shared.a11yAddressEnds),
                        style: TextStyle(
                          fontFamily: BrandFonts.mono,
                          fontSize: 11.5,
                          color: BrandColors.inkMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                size: 22,
                color: BrandColors.inkMuted,
              ),
            ],
          ),
        ),
      ),
    );

    // Its own Material: the box is painted over the page's, which would hide
    // the ink.
    return Material(
      type: MaterialType.transparency,
      child: !expanded
          ? head
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                head,
                _AddressRow(contact: contact),
                Padding(
                  padding: const EdgeInsets.fromLTRB(15, 11, 15, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: BrandButton.secondary(
                          label: i18n.shared.addressBookEdit,
                          dense: true,
                          onPressed: onEdit,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: BrandButton.ghost(
                          label: i18n.shared.addressBookDelete,
                          color: BrandColors.error,
                          dense: true,
                          onPressed: onDelete,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

/// The Monero address inside an open contact: logo, name and short address,
/// with copy (the whole address) and send.
class _AddressRow extends StatelessWidget {
  final Contact contact;
  const _AddressRow({required this.contact});

  void _copy(BuildContext context) {
    final i18n = AppLocalizations.of(context)!;
    // Treat as sensitive (auto-cleared) like other address/key copies.
    SecureClipboard.copy(_xmrAddress(contact));
    showCopyToast(context, i18n.shared.addressCopied);
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppLocalizations.of(context)!;
    final address = _xmrAddress(contact);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
      child: Row(
        children: [
          CoinMark(coinSymbol: 'XMR', iconAsset: xmrWallet(context)?.iconAsset ?? '', size: 34),
          const SizedBox(width: 12),
          Expanded(
            child: MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Monero',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                      color: BrandColors.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    shortAddress(address),
                    semanticsLabel: shortAddressSpoken(address, i18n.shared.a11yAddressEnds),
                    style: TextStyle(
                      fontFamily: BrandFonts.mono,
                      fontSize: 11.5,
                      color: BrandColors.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          SquareIconButton(
            icon: Icons.copy_outlined,
            semanticLabel: i18n.shared.a11yCopyValue(i18n.shared.address),
            onTap: () => _copy(context),
          ),
          const SizedBox(width: 8),
          BrandButton(
            label: i18n.shared.homeSend,
            icon: Icons.north_east,
            dense: true,
            expand: false,
            onPressed: () => Navigator.pushNamed(
              context,
              '/send',
              arguments: SendScreenArgs(
                destinationAddress: address,
                contact: contact,
                backLabel: i18n.shared.addressBookTitle,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Add / edit a single-address contact — a name and one Monero address.
class _ContactSheet extends StatefulWidget {
  final Contact? contact;

  const _ContactSheet({required this.contact});

  @override
  State<_ContactSheet> createState() => _ContactSheetState();
}

class _ContactSheetState extends State<_ContactSheet> {
  final _nameController = TextEditingController();
  // The address is set only via paste/scan (never typed), matching Spice.
  String? _address;
  bool _saving = false;
  String? _error;
  // Set when the last paste/scan wasn't a valid address; cleared on the next set.
  bool _invalidAddress = false;

  bool get _isEditing => widget.contact != null;

  @override
  void initState() {
    super.initState();
    if (widget.contact != null) {
      _nameController.text = widget.contact!.name;
      _address = _xmrAddress(widget.contact!);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  /// Accepts a bare address or a `monero:<address>?...` URI; null if invalid.
  String? _extractAddress(String raw) {
    final value = raw.trim();
    final uri = Uri.tryParse(value);
    if (uri != null && uri.scheme.toLowerCase() == 'monero') {
      return appWalletOf(context).isAddressValid(uri.path) ? uri.path : null;
    }
    return appWalletOf(context).isAddressValid(value) ? value : null;
  }

  void _setAddress(String? raw) {
    final address = raw == null ? null : _extractAddress(raw);
    if (address == null) {
      // Inline under the card, not a snackbar — the sheet covers snackbars.
      setState(() => _invalidAddress = true);
      return;
    }
    setState(() {
      _address = address;
      _error = null;
      _invalidAddress = false;
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (mounted) _setAddress(data?.text);
  }

  Future<void> _scan() async {
    final result = await Navigator.pushNamed(context, '/scan_qr');
    if (mounted && result is String) _setAddress(result);
  }

  Future<void> _save() async {
    final i18n = AppLocalizations.of(context)!;
    final name = _nameController.text.trim();
    final address = _address;
    if (name.isEmpty || address == null) {
      setState(() => _error = i18n.shared.fieldEmptyError);
      return;
    }

    setState(() => _saving = true);
    try {
      final model = Provider.of<ContactModel>(context, listen: false);
      if (widget.contact == null) {
        await model.addContact(name, {'XMR': address});
      } else {
        // Keep the addresses Skylight does not show (a contact shared with
        // Spice through the backup can hold BTC or ETH ones too).
        await model.updateContact(widget.contact!.id, name, {
          ...widget.contact!.addresses,
          'XMR': address,
        });
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        showBrandToast(context, i18n.shared.unknownError);
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppLocalizations.of(context)!;
    final name = _nameController.text.trim();
    // Desktop modal: the card owns the edge padding (like every other sheet).
    final hpad = isDesktopModal ? 0.0 : 22.0;

    // No keyboard padding here: showBrandSheet applies it once for the
    // whole sheet, and a second one lifts this clear off the keyboard.
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxSheetHeight(context)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(top: isDesktopModal ? 0 : 8),
              child: const SheetHandle(),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(hpad, 0, hpad, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SheetIcon(
                        icon: _isEditing ? Icons.edit_outlined : Icons.person_outline,
                        bg: BrandColors.surfaceTinted,
                        color: BrandColors.primaryDeep,
                      ),
                      const SizedBox(width: 11),
                      Semantics(
                        header: true,
                        namesRoute: true,
                        child: Text(
                          _isEditing
                              ? i18n.shared.addressBookEditContact
                              : i18n.shared.addressBookAddContact,
                          style: BrandText.sheetTitle,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  Text(
                    _isEditing ? i18n.addressBookEditDescription : i18n.addressBookAddDescription,
                    style: BrandText.bodyMuted.copyWith(fontSize: 13, height: 1.5),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(hpad, 0, hpad, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _nameField(name),
                    const SizedBox(height: 16),
                    _addressEntry(),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Semantics(
                        container: true,
                        liveRegion: true,
                        child: Text(
                          _error!,
                          style: BrandText.caption.copyWith(color: BrandColors.error),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(hpad, 18, hpad, isDesktopModal ? 0 : 8),
              child: Column(
                children: [
                  BrandButton(
                    label: _isEditing ? i18n.shared.addressBookUpdate : i18n.shared.save,
                    loading: _saving,
                    onPressed: (_saving || name.isEmpty || _address == null) ? null : _save,
                  ),
                  const SizedBox(height: 4),
                  BrandButton.ghost(
                    label: i18n.shared.cancel,
                    color: BrandColors.inkMuted,
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _nameField(String name) {
    final i18n = AppLocalizations.of(context)!;
    final filled = name.isNotEmpty;
    return SectionCard(
      label: i18n.shared.addressBookContactName,
      icon: HeadingIcons.contact,
      gap: 9,
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
      borderColor: filled ? null : BrandColors.inputBorder,
      child: Row(
        children: [
          if (filled)
            ContactTile(name: name, size: 34)
          else
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: BrandColors.surfaceTinted,
                borderRadius: BorderRadius.circular(34 * 0.3),
              ),
              child: Icon(Icons.person_outline, size: 17, color: BrandColors.inkDisabled),
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Semantics(
              label: i18n.shared.addressBookContactName,
              child: TextField(
                controller: _nameController,
                onChanged: (_) => setState(() {}),
                textCapitalization: TextCapitalization.words,
                style: TextStyle(fontSize: 14.5, height: 1.3, color: BrandColors.ink),
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: i18n.shared.addressBookNameHint,
                  hintStyle: TextStyle(fontSize: 14.5, color: BrandColors.inkFaint),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Without an address, the ways to add one; with one, the row that To on Send
  /// shows for it.
  Widget _addressEntry() {
    final i18n = AppLocalizations.of(context)!;
    final address = _address;
    Widget logo(double size) =>
        CoinMark(coinSymbol: 'XMR', iconAsset: xmrWallet(context)?.iconAsset ?? '', size: size);

    return SectionCard(
      label: i18n.shared.address,
      icon: HeadingIcons.wallet,
      gap: address == null ? 6 : 9,
      padding: const EdgeInsets.all(13),
      borderColor: _invalidAddress ? BrandColors.error : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (address != null)
            Row(
              children: [
                logo(34),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(
                    shortAddress(address),
                    semanticsLabel: shortAddressSpoken(address, i18n.shared.a11yAddressEnds),
                    style: TextStyle(
                      fontFamily: BrandFonts.mono,
                      fontSize: 14.5,
                      height: 20 / 14.5,
                      fontWeight: FontWeight.w700,
                      color: BrandColors.ink,
                    ),
                  ),
                ),
                const SizedBox(width: 11),
                Tappable(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() {
                    _address = null;
                    _invalidAddress = false;
                  }),
                  semanticLabel: i18n.shared.a11yClear,
                  focusRadius: BorderRadius.circular(17),
                  child: Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: BrandColors.surfaceSunken,
                      shape: BoxShape.circle,
                      border: Border.all(color: BrandColors.border),
                    ),
                    child: Icon(Icons.close, size: 15, color: BrandColors.ink),
                  ),
                ),
              ],
            )
          else
            EmptyAddressRow(
              mark: logo(30),
              label: Text(
                'Monero',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: BrandColors.inkFaint,
                ),
              ),
              buttons: [
                MiniActionButton(
                  bordered: true,
                  icon: Icons.content_paste_outlined,
                  label: i18n.shared.sendPasteButton,
                  onTap: _paste,
                ),
                if (Platform.isAndroid || Platform.isIOS)
                  MiniActionButton(
                    bordered: true,
                    icon: Icons.qr_code_scanner,
                    label: i18n.shared.sendScanButton,
                    onTap: _scan,
                  ),
              ],
            ),
          if (_invalidAddress) ...[
            const SizedBox(height: 9),
            Semantics(
              container: true,
              liveRegion: true,
              child: Text(
                i18n.sendInvalidAddressError,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  height: 1.36,
                  color: BrandColors.error,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
