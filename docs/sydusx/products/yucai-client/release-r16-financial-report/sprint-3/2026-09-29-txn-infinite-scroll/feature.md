---
title: 交易列表无限滚动改版(按月分组 + 滚动加载 + 月小计)
keywords: [无限滚动, 按月分组, 月小计, 滚动加载, 交易记录分页, txn-infinite-scroll]
---

# Feature — 交易列表无限滚动改版(R16 sprint-3 归档)

> 2026-12-16 文档布局迁移时归入。这是一件 2026-09-29 直接在 main 上做完的热修(R16 发版记录里的「无限滚动+月小计」),当时没有立功能目录,只有一份任务简报。本文件只记可以核实的事实;需求原文见同目录的 [backlog-infinite-scroll-transactions.md](backlog-infinite-scroll-transactions.md)。分组显示后来由 R25 的 F81 修改,见 [F81 spec](../../../release-r25-list-page-interactions/sprint-1/f81-txn-list-interactions/spec.md)。

## Description

任务简报定的范围:交易记录页从「页条分页」改为「按月分组 + 滚动到底自动加载」,月份组头带当月收入 / 支出小计,加载完后页脚显示已全部加载的笔数。

## Stories

- [x] S1: 交易记录页按月分组 + 滚动到底自动加载 + 月小计 —— 以提交 `b2acee32` 的说明为准

## 事实

- 提交:`b2acee32`(2026-09-29,`feat(transaction): 列表无限滚动改版 —— 按月分组+滚动加载+月小计(反馈#2-B)`)
- 发布:首次随 v1.1.0(2026-09-30)

## Keywords

`无限滚动` `按月分组` `月小计` `滚动加载` `交易记录分页` `txn-infinite-scroll`
