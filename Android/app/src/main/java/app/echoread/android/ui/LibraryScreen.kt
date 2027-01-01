package app.echoread.android.ui

import android.graphics.BitmapFactory
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items as lazyListItems
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Sort
import androidx.compose.material.icons.automirrored.filled.ViewList
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Book
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.CreateNewFolder
import androidx.compose.material.icons.filled.FilterList
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.SystemUpdateAlt
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.echoread.android.core.*
import java.io.File

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun LibraryScreen(
    manifest: LibraryDataManifest,
    resolveCover: (BookRecord) -> File?,
    onImportClick: () -> Unit,
    onScanLocalClick: () -> Unit,
    onOpenBook: (BookRecord) -> Unit,
    onDeleteBook: (BookRecord, Boolean) -> Unit,
    onCreateCollection: (String) -> Unit,
    onRenameCollection: (String, String) -> Unit,
    onDeleteCollection: (String) -> Unit,
    onMoveBookToCollection: (BookRecord, String) -> Unit,
    onUpdateBookMeta: (BookRecord) -> Unit = {},
    onReplaceBookCover: (BookRecord, Uri) -> Unit = { _, _ -> },
    onBatchMoveBooks: (Set<String>, String) -> Unit = { _, _ -> },
    onBatchDeleteBooks: (Set<String>, Boolean) -> Unit = { _, _ -> },
    statusMessage: String?,
    hasUpdateBadge: Boolean = false,
    onCheckUpdateClick: () -> Unit = {}
) {
    val context = LocalContext.current
    val theme = ReaderTheme.fromKey(manifest.settings.theme)
    var searchQuery by remember { mutableStateOf("") }
    var selectedFilter by remember { mutableStateOf("__ALL__") } // "__ALL__", "__RECENT__", "__UNGROUPED__", or collection name
    var sortKey by remember { mutableStateOf("recent") } // recent | added | title | progress | time
    var statusFilterKey by remember { mutableStateOf("all") } // all | reading | unread | finished | epub | pdf | other
    var isListView by remember { mutableStateOf(false) }
    var isSelectionMode by remember { mutableStateOf(false) }
    var selectedBookIds by remember { mutableStateOf<Set<String>>(emptySet()) }
    var showSortMenu by remember { mutableStateOf(false) }
    var showStatusFilterMenu by remember { mutableStateOf(false) }
    var showBatchMoveMenu by remember { mutableStateOf(false) }
    var showBatchDeleteDialog by remember { mutableStateOf(false) }
    var batchDeleteFiles by remember { mutableStateOf(false) }
    var bookToManage by remember { mutableStateOf<BookRecord?>(null) }
    var editTitleDraft by remember { mutableStateOf("") }
    var editAuthorDraft by remember { mutableStateOf("") }
    var deleteLocalFile by remember { mutableStateOf(false) }
    var showNewGroupDialog by remember { mutableStateOf(false) }
    var newGroupName by remember { mutableStateOf("") }
    var groupToEdit by remember { mutableStateOf<String?>(null) }
    var renameGroupDraft by remember { mutableStateOf("") }

    val coverPickerLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument()
    ) { uri: Uri? ->
        val target = bookToManage
        if (uri != null && target != null) {
            onReplaceBookCover(target, uri)
            bookToManage = null
        }
    }

    val filteredBooks = remember(manifest.books, searchQuery, selectedFilter, sortKey, statusFilterKey) {
        var base = when (selectedFilter) {
            "__ALL__" -> manifest.books
            "__RECENT__" -> manifest.books.filter { it.lastOpenedAt != null }
            "__UNGROUPED__" -> manifest.books.filter { it.collectionName.isBlank() || it.collectionName == "默认分组" }
            else -> manifest.books.filter { it.collectionName == selectedFilter }
        }
        base = when (statusFilterKey) {
            "reading" -> base.filter { it.progressFraction > 0.005 && it.progressFraction < 0.99 }
            "unread" -> base.filter { it.progressFraction <= 0.005 }
            "finished" -> base.filter { it.progressFraction >= 0.99 }
            "epub" -> base.filter { it.format.equals("epub", ignoreCase = true) }
            "pdf" -> base.filter { it.format.equals("pdf", ignoreCase = true) }
            "other" -> base.filter { !it.format.equals("epub", true) && !it.format.equals("pdf", true) }
            else -> base
        }
        val q = searchQuery.trim().lowercase()
        if (q.isNotEmpty()) {
            base = base.filter {
                it.title.lowercase().contains(q) || it.author.lowercase().contains(q)
            }
        }
        base.sortedWith(
            compareByDescending<BookRecord> { it.isPinned }.then(
                when (sortKey) {
                    "added" -> compareByDescending<BookRecord> { it.addedAt }
                    "title" -> compareBy<BookRecord> { it.title.lowercase() }
                    "progress" -> compareByDescending<BookRecord> { it.progressFraction }
                    "time" -> compareByDescending<BookRecord> { it.readingSeconds }
                    else -> compareByDescending<BookRecord> { it.lastOpenedAt ?: it.addedAt }
                }
            )
        )
    }

    Scaffold(
        containerColor = theme.bgColor,
        floatingActionButton = {
            ExtendedFloatingActionButton(
                onClick = onImportClick,
                containerColor = theme.detailColor,
                contentColor = theme.bgColor,
                icon = { Icon(Icons.Default.Add, contentDescription = null) },
                text = { Text(L10n.t("导入书籍", "Import"), fontWeight = FontWeight.Medium) }
            )
        }
    ) { innerPadding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
                .padding(horizontal = 16.dp)
        ) {
            // Header
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 12.dp, bottom = 10.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = L10n.t("阅声", "EchoRead"),
                        fontSize = 26.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = theme.textColor
                    )
                    Text(
                        text = L10n.t(
                            "纯本地离线书库 · 共 ${manifest.books.size} 本 · 支持 16 种格式",
                            "Local Offline Library · ${manifest.books.size} books · 16 formats"
                        ),
                        fontSize = 11.sp,
                        color = theme.textColor.copy(alpha = 0.58f)
                    )
                }
                Surface(
                    onClick = { L10n.toggleQuick(context) },
                    shape = RoundedCornerShape(999.dp),
                    color = theme.sideColor.copy(alpha = 0.55f),
                    modifier = Modifier.padding(end = 2.dp)
                ) {
                    Text(
                        text = if (L10n.isEnglish) "中文" else "EN",
                        fontSize = 11.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = theme.detailColor,
                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp)
                    )
                }
                IconButton(onClick = onCheckUpdateClick) {
                    Box {
                        Icon(
                            Icons.Default.SystemUpdateAlt,
                            contentDescription = L10n.t("检查更新", "Check for Updates"),
                            tint = if (hasUpdateBadge) theme.detailColor else theme.textColor.copy(alpha = 0.78f)
                        )
                        if (hasUpdateBadge) {
                            Box(
                                modifier = Modifier
                                    .size(8.dp)
                                    .clip(CircleShape)
                                    .background(androidx.compose.ui.graphics.Color(0xFFD32F2F))
                                    .align(Alignment.TopEnd)
                            )
                        }
                    }
                }
                IconButton(onClick = onScanLocalClick) {
                    Icon(Icons.Default.Refresh, contentDescription = L10n.t("扫描本地书库", "Scan Local Library"), tint = theme.textColor.copy(alpha = 0.78f))
                }
                IconButton(onClick = {
                    newGroupName = ""
                    showNewGroupDialog = true
                }) {
                    Icon(Icons.Default.CreateNewFolder, contentDescription = L10n.t("新建分组", "New Group"), tint = theme.textColor.copy(alpha = 0.78f))
                }
            }

            // Search bar + Sort + Filter + Grid/List + Select
            Row(
                modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                OutlinedTextField(
                    value = searchQuery,
                    onValueChange = { searchQuery = it },
                    modifier = Modifier.weight(1f),
                    placeholder = { Text(L10n.t("搜索书名或作者", "Search"), fontSize = 13.sp, color = theme.textColor.copy(alpha = 0.45f)) },
                    leadingIcon = { Icon(Icons.Default.Search, contentDescription = null, tint = theme.textColor.copy(alpha = 0.55f)) },
                    trailingIcon = {
                        if (searchQuery.isNotEmpty()) {
                            IconButton(onClick = { searchQuery = "" }) {
                                Icon(Icons.Default.Close, contentDescription = L10n.t("清除", "Clear"), tint = theme.textColor.copy(alpha = 0.55f))
                            }
                        }
                    },
                    singleLine = true,
                    shape = RoundedCornerShape(14.dp),
                    colors = OutlinedTextFieldDefaults.colors(
                        focusedBorderColor = theme.accentColor,
                        unfocusedBorderColor = theme.textColor.copy(alpha = 0.14f),
                        focusedTextColor = theme.textColor,
                        unfocusedTextColor = theme.textColor,
                        focusedContainerColor = theme.sideColor.copy(alpha = 0.35f),
                        unfocusedContainerColor = theme.sideColor.copy(alpha = 0.25f)
                    )
                )

                Box {
                    IconButton(onClick = { showSortMenu = true }) {
                        Icon(Icons.AutoMirrored.Filled.Sort, contentDescription = L10n.t("排序", "Sort"), tint = theme.textColor.copy(alpha = 0.8f))
                    }
                    DropdownMenu(expanded = showSortMenu, onDismissRequest = { showSortMenu = false }) {
                        listOf(
                            "recent" to L10n.t("最近阅读", "Recently Read"),
                            "added" to L10n.t("最近导入", "Recently Added"),
                            "title" to L10n.t("书名排序", "Title"),
                            "progress" to L10n.t("阅读进度", "Progress"),
                            "time" to L10n.t("阅读时长", "Reading Time")
                        ).forEach { (k, label) ->
                            DropdownMenuItem(
                                text = { Text((if (sortKey == k) "✓ " else "") + label, fontSize = 13.sp) },
                                onClick = { sortKey = k; showSortMenu = false }
                            )
                        }
                    }
                }

                Box {
                    IconButton(onClick = { showStatusFilterMenu = true }) {
                        Icon(
                            Icons.Default.FilterList,
                            contentDescription = L10n.t("筛选", "Filter"),
                            tint = if (statusFilterKey == "all") theme.textColor.copy(alpha = 0.8f) else theme.detailColor
                        )
                    }
                    DropdownMenu(expanded = showStatusFilterMenu, onDismissRequest = { showStatusFilterMenu = false }) {
                        listOf(
                            "all" to L10n.t("全部状态", "All"),
                            "reading" to L10n.t("在读", "Reading"),
                            "unread" to L10n.t("未读", "Unread"),
                            "finished" to L10n.t("已读", "Finished"),
                            "epub" to "EPUB",
                            "pdf" to "PDF",
                            "other" to L10n.t("其他格式", "Other")
                        ).forEach { (k, label) ->
                            DropdownMenuItem(
                                text = { Text((if (statusFilterKey == k) "✓ " else "") + label, fontSize = 13.sp) },
                                onClick = { statusFilterKey = k; showStatusFilterMenu = false }
                            )
                        }
                    }
                }

                IconButton(onClick = { isListView = !isListView }) {
                    Icon(
                        if (isListView) Icons.Default.GridView else Icons.AutoMirrored.Filled.ViewList,
                        contentDescription = L10n.t("切换视图", "Toggle View"),
                        tint = theme.textColor.copy(alpha = 0.8f)
                    )
                }

                TextButton(
                    onClick = {
                        isSelectionMode = !isSelectionMode
                        if (!isSelectionMode) selectedBookIds = emptySet()
                    },
                    contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp)
                ) {
                    Text(
                        text = if (isSelectionMode) L10n.t("完成", "Done") else L10n.t("选择", "Select"),
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = theme.detailColor
                    )
                }
            }

            if (isSelectionMode) {
                Surface(
                    color = theme.detailColor.copy(alpha = 0.12f),
                    shape = RoundedCornerShape(10.dp),
                    modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp)
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Text(L10n.t("已选 ${selectedBookIds.size} 本", "${selectedBookIds.size} selected"), fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = theme.detailColor)
                        TextButton(
                            onClick = {
                                selectedBookIds = if (selectedBookIds.size == filteredBooks.size) emptySet() else filteredBooks.map { it.id }.toSet()
                            },
                            contentPadding = PaddingValues(horizontal = 6.dp, vertical = 2.dp)
                        ) {
                            Text(if (selectedBookIds.size == filteredBooks.size) L10n.t("取消全选", "Clear") else L10n.t("全选", "All"), fontSize = 12.sp)
                        }
                        Spacer(Modifier.weight(1f))
                        Box {
                            TextButton(enabled = selectedBookIds.isNotEmpty(), onClick = { showBatchMoveMenu = true }) {
                                Text(L10n.t("移入分组", "Move"), fontSize = 12.sp)
                            }
                            DropdownMenu(expanded = showBatchMoveMenu, onDismissRequest = { showBatchMoveMenu = false }) {
                                DropdownMenuItem(
                                    text = { Text(L10n.t("未分组", "Ungrouped"), fontSize = 13.sp) },
                                    onClick = {
                                        onBatchMoveBooks(selectedBookIds, "默认分组")
                                        selectedBookIds = emptySet(); isSelectionMode = false; showBatchMoveMenu = false
                                    }
                                )
                                manifest.collections.filter { it != "默认分组" }.forEach { col ->
                                    DropdownMenuItem(
                                        text = { Text(col, fontSize = 13.sp) },
                                        onClick = {
                                            onBatchMoveBooks(selectedBookIds, col)
                                            selectedBookIds = emptySet(); isSelectionMode = false; showBatchMoveMenu = false
                                        }
                                    )
                                }
                            }
                        }
                        TextButton(enabled = selectedBookIds.isNotEmpty(), onClick = { batchDeleteFiles = false; showBatchDeleteDialog = true }) {
                            Text(L10n.t("删除", "Delete"), fontSize = 12.sp, color = MaterialTheme.colorScheme.error)
                        }
                    }
                }
            }

            // Filter & Group tabs (horizontally scrollable)
            Row(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState())
                    .padding(bottom = 12.dp)
            ) {
                val chipColors = FilterChipDefaults.filterChipColors(
                    containerColor = theme.sideColor.copy(alpha = 0.35f),
                    labelColor = theme.textColor.copy(alpha = 0.78f),
                    selectedContainerColor = theme.detailColor.copy(alpha = 0.16f),
                    selectedLabelColor = theme.detailColor
                )
                @Composable
                fun chipBorder(isSelected: Boolean) = FilterChipDefaults.filterChipBorder(
                    enabled = true,
                    selected = isSelected,
                    borderColor = theme.textColor.copy(alpha = 0.16f),
                    selectedBorderColor = theme.detailColor.copy(alpha = 0.45f)
                )
                FilterChip(
                    selected = selectedFilter == "__ALL__",
                    onClick = { selectedFilter = "__ALL__" },
                    label = { Text(L10n.t("全部 (${manifest.books.size})", "All (${manifest.books.size})")) },
                    colors = chipColors,
                    border = chipBorder(selectedFilter == "__ALL__")
                )
                FilterChip(
                    selected = selectedFilter == "__RECENT__",
                    onClick = { selectedFilter = "__RECENT__" },
                    label = { Text(L10n.t("最近阅读", "Recent")) },
                    colors = chipColors,
                    border = chipBorder(selectedFilter == "__RECENT__")
                )
                val ungroupedCount = manifest.books.count { it.collectionName.isBlank() || it.collectionName == "默认分组" }
                FilterChip(
                    selected = selectedFilter == "__UNGROUPED__",
                    onClick = { selectedFilter = "__UNGROUPED__" },
                    label = { Text(L10n.t("未分组 ($ungroupedCount)", "Ungrouped ($ungroupedCount)")) },
                    colors = chipColors,
                    border = chipBorder(selectedFilter == "__UNGROUPED__")
                )
                manifest.collections.forEach { groupName ->
                    val active = selectedFilter == groupName
                    val count = manifest.books.count { it.collectionName == groupName }
                    val displayGroup = if (groupName == "默认分组") L10n.t("默认分组", "Default") else groupName
                    Surface(
                        shape = RoundedCornerShape(8.dp),
                        color = if (active) theme.detailColor.copy(alpha = 0.16f) else theme.sideColor.copy(alpha = 0.35f),
                        modifier = Modifier
                            .height(32.dp)
                            .border(
                                width = 1.dp,
                                color = if (active) theme.detailColor.copy(alpha = 0.45f) else theme.textColor.copy(alpha = 0.16f),
                                shape = RoundedCornerShape(8.dp)
                            )
                            .combinedClickable(
                                onClick = { selectedFilter = groupName },
                                onLongClick = {
                                    if (groupName != "默认分组") {
                                        renameGroupDraft = groupName
                                        groupToEdit = groupName
                                    }
                                }
                            )
                    ) {
                        Box(contentAlignment = Alignment.Center, modifier = Modifier.padding(horizontal = 12.dp)) {
                            Text(
                                text = "$displayGroup ($count)",
                                fontSize = 13.sp,
                                color = if (active) theme.detailColor else theme.textColor.copy(alpha = 0.78f),
                                fontWeight = if (active) FontWeight.Medium else FontWeight.Normal,
                                maxLines = 1
                            )
                        }
                    }
                }
            }

            if (statusMessage != null) {
                Surface(
                    color = theme.sideColor,
                    shape = RoundedCornerShape(10.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(bottom = 10.dp)
                ) {
                    Text(
                        text = statusMessage,
                        fontSize = 12.sp,
                        color = theme.textColor,
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp)
                    )
                }
            }

            if (filteredBooks.isEmpty()) {
                Box(
                    modifier = Modifier.fillMaxSize(),
                    contentAlignment = Alignment.Center
                ) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Icon(
                            Icons.Default.Book,
                            contentDescription = null,
                            tint = theme.accentColor.copy(alpha = 0.5f),
                            modifier = Modifier.size(56.dp)
                        )
                        Spacer(Modifier.height(12.dp))
                        Text(
                            text = if (manifest.books.isEmpty()) L10n.t("书架还是空的", "Your Library is Empty") else L10n.t("未找到匹配书籍", "No Matching Books"),
                            fontSize = 17.sp,
                            fontWeight = FontWeight.Medium,
                            color = theme.textColor
                        )
                        Spacer(Modifier.height(6.dp))
                        Text(
                            text = L10n.t("点击右下角「导入书籍」，支持 EPUB / PDF / TXT（100% 离线）", "Tap \"Import\" to add EPUB / PDF / TXT / Markdown books (100% offline)"),
                            fontSize = 13.sp,
                            color = theme.textColor.copy(alpha = 0.58f),
                            textAlign = TextAlign.Center,
                            modifier = Modifier.padding(horizontal = 24.dp)
                        )
                    }
                }
            } else if (isListView) {
                LazyColumn(
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                    contentPadding = PaddingValues(bottom = 88.dp)
                ) {
                    lazyListItems(filteredBooks, key = { it.id }) { book ->
                        val isSel = book.id in selectedBookIds
                        Surface(
                            shape = RoundedCornerShape(12.dp),
                            color = if (isSel) theme.detailColor.copy(alpha = 0.14f) else theme.sideColor.copy(alpha = 0.45f),
                            modifier = Modifier
                                .fillMaxWidth()
                                .combinedClickable(
                                    onClick = {
                                        if (isSelectionMode) {
                                            selectedBookIds = if (isSel) selectedBookIds - book.id else selectedBookIds + book.id
                                        } else onOpenBook(book)
                                    },
                                    onLongClick = {
                                        deleteLocalFile = false
                                        editTitleDraft = book.title
                                        editAuthorDraft = book.author
                                        bookToManage = book
                                    }
                                )
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth().padding(10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp)
                            ) {
                                if (isSelectionMode) {
                                    Icon(
                                        Icons.Default.CheckCircle,
                                        contentDescription = null,
                                        tint = if (isSel) theme.detailColor else theme.textColor.copy(alpha = 0.25f)
                                    )
                                }
                                Column(modifier = Modifier.weight(1f)) {
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                        if (book.isPinned) {
                                            Icon(Icons.Default.PushPin, contentDescription = null, tint = theme.detailColor, modifier = Modifier.size(13.dp))
                                        }
                                        Text(book.title, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = theme.textColor, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                    val pct = (book.progressFraction * 100).toInt().coerceIn(0, 100)
                                    Text(
                                        "${book.author} · ${book.format.uppercase()} · $pct%",
                                        fontSize = 11.sp,
                                        color = theme.textColor.copy(alpha = 0.62f),
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis
                                    )
                                }
                            }
                        }
                    }
                }
            } else {
                LazyVerticalGrid(
                    columns = GridCells.Adaptive(minSize = 106.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    contentPadding = PaddingValues(bottom = 88.dp)
                ) {
                    items(filteredBooks, key = { it.id }) { book ->
                        val isSel = book.id in selectedBookIds
                        BookGridCard(
                            book = book,
                            coverFile = resolveCover(book),
                            theme = theme,
                            isSelectionMode = isSelectionMode,
                            isSelected = isSel,
                            onClick = {
                                if (isSelectionMode) {
                                    selectedBookIds = if (isSel) selectedBookIds - book.id else selectedBookIds + book.id
                                } else onOpenBook(book)
                            },
                            onLongClick = {
                                deleteLocalFile = false
                                editTitleDraft = book.title
                                editAuthorDraft = book.author
                                bookToManage = book
                            }
                        )
                    }
                }
            }
        }
    }

    bookToManage?.let { target ->
        AlertDialog(
            onDismissRequest = { bookToManage = null },
            containerColor = theme.sideColor,
            titleContentColor = theme.textColor,
            textContentColor = theme.textColor,
            title = { Text(L10n.t("管理书籍", "Manage Book")) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedTextField(
                        value = editTitleDraft,
                        onValueChange = { editTitleDraft = it },
                        label = { Text(L10n.t("书名", "Title"), fontSize = 12.sp) },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    OutlinedTextField(
                        value = editAuthorDraft,
                        onValueChange = { editAuthorDraft = it },
                        label = { Text(L10n.t("作者", "Author"), fontSize = 12.sp) },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(
                            onClick = {
                                onUpdateBookMeta(target.copy(isPinned = !target.isPinned))
                                bookToManage = null
                            }
                        ) {
                            Text(if (target.isPinned) L10n.t("取消置顶", "Unpin") else L10n.t("置顶", "Pin"), fontSize = 12.sp)
                        }
                        OutlinedButton(onClick = { coverPickerLauncher.launch(arrayOf("image/*")) }) {
                            Text(L10n.t("更换封面", "Change Cover"), fontSize = 12.sp)
                        }
                    }
                    Text(L10n.t("移动到分组", "Move to Group"), fontSize = 12.sp, fontWeight = FontWeight.Medium)
                    Row(
                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        manifest.collections.forEach { g ->
                            val isCurrent = target.collectionName == g
                            val displayG = if (g == "默认分组") L10n.t("未分组", "Ungrouped") else g
                            FilterChip(
                                selected = isCurrent,
                                onClick = {
                                    onMoveBookToCollection(target, g)
                                    bookToManage = null
                                },
                                label = { Text(displayG, fontSize = 12.sp) }
                            )
                        }
                    }
                    HorizontalDivider()
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(
                            checked = deleteLocalFile,
                            onCheckedChange = { deleteLocalFile = it }
                        )
                        Text(L10n.t("移除时同时删除本地原书文件", "Also delete local book file"), fontSize = 13.sp)
                    }
                }
            },
            confirmButton = {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    TextButton(onClick = {
                        onDeleteBook(target, deleteLocalFile)
                        bookToManage = null
                    }) {
                        Text(L10n.t("删除", "Delete"), color = MaterialTheme.colorScheme.error)
                    }
                    TextButton(onClick = {
                        val t = editTitleDraft.trim().ifEmpty { target.title }
                        onUpdateBookMeta(target.copy(title = t, author = editAuthorDraft.trim()))
                        bookToManage = null
                    }) {
                        Text(L10n.t("保存", "Save"))
                    }
                }
            },
            dismissButton = {
                TextButton(onClick = { bookToManage = null }) { Text(L10n.t("关闭", "Close")) }
            }
        )
    }

    if (showBatchDeleteDialog) {
        AlertDialog(
            onDismissRequest = { showBatchDeleteDialog = false },
            containerColor = theme.sideColor,
            titleContentColor = theme.textColor,
            textContentColor = theme.textColor,
            title = { Text(L10n.t("批量删除 ${selectedBookIds.size} 本书？", "Delete ${selectedBookIds.size} books?")) },
            text = {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(checked = batchDeleteFiles, onCheckedChange = { batchDeleteFiles = it })
                    Text(L10n.t("同时删除本地原书文件", "Also delete local book files"), fontSize = 13.sp)
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    onBatchDeleteBooks(selectedBookIds, batchDeleteFiles)
                    selectedBookIds = emptySet()
                    isSelectionMode = false
                    showBatchDeleteDialog = false
                }) { Text(L10n.t("确认删除", "Delete"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = {
                TextButton(onClick = { showBatchDeleteDialog = false }) { Text(L10n.t("取消", "Cancel")) }
            }
        )
    }

    if (showNewGroupDialog) {
        AlertDialog(
            onDismissRequest = { showNewGroupDialog = false },
            containerColor = theme.sideColor,
            titleContentColor = theme.textColor,
            textContentColor = theme.textColor,
            title = { Text(L10n.t("新建分组", "New Group")) },
            text = {
                OutlinedTextField(
                    value = newGroupName,
                    onValueChange = { newGroupName = it },
                    placeholder = { Text(L10n.t("例如：建筑、小说、哲学", "e.g. Architecture, Fiction, History")) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    val trimmed = newGroupName.trim()
                    if (trimmed.isNotEmpty()) onCreateCollection(trimmed)
                    showNewGroupDialog = false
                }) { Text(L10n.t("创建", "Create")) }
            },
            dismissButton = {
                TextButton(onClick = { showNewGroupDialog = false }) { Text(L10n.t("取消", "Cancel")) }
            }
        )
    }

    groupToEdit?.let { oldName ->
        AlertDialog(
            onDismissRequest = { groupToEdit = null },
            containerColor = theme.sideColor,
            titleContentColor = theme.textColor,
            textContentColor = theme.textColor,
            title = { Text(L10n.t("管理分组「$oldName」", "Manage Group \"$oldName\"")) },
            text = {
                OutlinedTextField(
                    value = renameGroupDraft,
                    onValueChange = { renameGroupDraft = it },
                    label = { Text(L10n.t("重命名", "Rename")) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    val trimmed = renameGroupDraft.trim()
                    if (trimmed.isNotEmpty() && trimmed != oldName) {
                        onRenameCollection(oldName, trimmed)
                        if (selectedFilter == oldName) selectedFilter = trimmed
                    }
                    groupToEdit = null
                }) { Text(L10n.t("保存", "Save")) }
            },
            dismissButton = {
                TextButton(onClick = {
                    onDeleteCollection(oldName)
                    if (selectedFilter == oldName) selectedFilter = "__ALL__"
                    groupToEdit = null
                }) { Text(L10n.t("删除分组", "Delete Group"), color = MaterialTheme.colorScheme.error) }
            }
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun BookGridCard(
    book: BookRecord,
    coverFile: File?,
    theme: ReaderTheme,
    isSelectionMode: Boolean = false,
    isSelected: Boolean = false,
    onClick: () -> Unit,
    onLongClick: () -> Unit
) {
    val coverBitmap = remember(coverFile?.absolutePath) {
        coverFile?.takeIf { it.exists() }?.let {
            try { BitmapFactory.decodeFile(it.absolutePath)?.asImageBitmap() } catch (_: Exception) { null }
        }
    }
    val pct = (book.progressFraction * 100).toInt().coerceIn(0, 100)

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .combinedClickable(onClick = onClick, onLongClick = onLongClick)
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(0.72f)
                .clip(RoundedCornerShape(10.dp))
                .background(theme.sideColor)
                .border(0.75.dp, theme.textColor.copy(alpha = 0.12f), RoundedCornerShape(10.dp))
        ) {
            if (coverBitmap != null) {
                Image(
                    bitmap = coverBitmap,
                    contentDescription = book.title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize()
                )
            } else {
                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(10.dp),
                    verticalArrangement = Arrangement.SpaceBetween
                ) {
                    Text(
                        text = book.format.uppercase(),
                        fontSize = 10.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = theme.detailColor
                    )
                    Text(
                        text = book.title,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = theme.textColor,
                        maxLines = 4,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        text = book.author,
                        fontSize = 10.sp,
                        color = theme.textColor.copy(alpha = 0.6f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }

            if (book.isPinned) {
                Surface(
                    color = theme.detailColor,
                    shape = CircleShape,
                    modifier = Modifier.align(Alignment.TopEnd).padding(6.dp)
                ) {
                    Icon(
                        Icons.Default.PushPin,
                        contentDescription = null,
                        tint = theme.bgColor,
                        modifier = Modifier.padding(4.dp).size(12.dp)
                    )
                }
            }
            if (isSelectionMode) {
                Icon(
                    Icons.Default.CheckCircle,
                    contentDescription = null,
                    tint = if (isSelected) theme.detailColor else theme.bgColor.copy(alpha = 0.78f),
                    modifier = Modifier.align(Alignment.TopStart).padding(6.dp).size(20.dp)
                )
            }
            if (pct > 0) {
                Surface(
                    color = theme.textColor.copy(alpha = 0.78f),
                    shape = CircleShape,
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(6.dp)
                ) {
                    Text(
                        text = "$pct%",
                        fontSize = 9.sp,
                        color = theme.bgColor,
                        modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp)
                    )
                }
            }
        }
        Spacer(Modifier.height(6.dp))
        Text(
            text = book.title,
            fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
            color = theme.textColor,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            lineHeight = 17.sp
        )
    }
}
