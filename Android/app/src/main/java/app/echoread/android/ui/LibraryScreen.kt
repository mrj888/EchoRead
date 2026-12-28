package app.echoread.android.ui

import android.graphics.BitmapFactory
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Book
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.CreateNewFolder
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
    statusMessage: String?,
    hasUpdateBadge: Boolean = false,
    onCheckUpdateClick: () -> Unit = {}
) {
    val context = LocalContext.current
    val theme = ReaderTheme.fromKey(manifest.settings.theme)
    var searchQuery by remember { mutableStateOf("") }
    var selectedFilter by remember { mutableStateOf("__ALL__") } // "__ALL__", "__RECENT__", or collection name
    var bookToManage by remember { mutableStateOf<BookRecord?>(null) }
    var deleteLocalFile by remember { mutableStateOf(false) }
    var showNewGroupDialog by remember { mutableStateOf(false) }
    var newGroupName by remember { mutableStateOf("") }
    var groupToEdit by remember { mutableStateOf<String?>(null) }
    var renameGroupDraft by remember { mutableStateOf("") }

    val filteredBooks = remember(manifest.books, searchQuery, selectedFilter) {
        val base = when (selectedFilter) {
            "__ALL__" -> manifest.books
            "__RECENT__" -> manifest.books.filter { it.lastOpenedAt != null }.sortedByDescending { it.lastOpenedAt }
            else -> manifest.books.filter { it.collectionName == selectedFilter }
        }
        val q = searchQuery.trim().lowercase()
        if (q.isEmpty()) base else base.filter {
            it.title.lowercase().contains(q) || it.author.lowercase().contains(q)
        }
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

            // Search bar
            OutlinedTextField(
                value = searchQuery,
                onValueChange = { searchQuery = it },
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = 10.dp),
                placeholder = { Text(L10n.t("搜索书名或作者", "Search title or author"), fontSize = 14.sp, color = theme.textColor.copy(alpha = 0.45f)) },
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
            } else {
                LazyVerticalGrid(
                    columns = GridCells.Adaptive(minSize = 106.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    contentPadding = PaddingValues(bottom = 88.dp)
                ) {
                    items(filteredBooks, key = { it.id }) { book ->
                        BookGridCard(
                            book = book,
                            coverFile = resolveCover(book),
                            theme = theme,
                            onClick = { onOpenBook(book) },
                            onLongClick = {
                                deleteLocalFile = false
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
            title = { Text(L10n.t("管理《${target.title}》", "Manage \"${target.title}\"")) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(L10n.t("移动到分组", "Move to Group"), fontSize = 12.sp, fontWeight = FontWeight.Medium)
                    Row(
                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        manifest.collections.forEach { g ->
                            val isCurrent = target.collectionName == g
                            val displayG = if (g == "默认分组") L10n.t("默认分组", "Default") else g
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
                TextButton(onClick = {
                    onDeleteBook(target, deleteLocalFile)
                    bookToManage = null
                }) {
                    Text(L10n.t("移出书架", "Remove"), color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { bookToManage = null }) { Text(L10n.t("关闭", "Close")) }
            }
        )
    }

    if (showNewGroupDialog) {
        AlertDialog(
            onDismissRequest = { showNewGroupDialog = false },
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
